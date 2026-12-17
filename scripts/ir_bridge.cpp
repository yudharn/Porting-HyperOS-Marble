// SPDX-License-Identifier: Apache-2.0
//
// marble ir-bridge: exposes the AIDL android.hardware.ir.IConsumerIr/default
// HAL expected by the Android 17 framework on top of the stock marble vendor
// legacy consumerir HAL module (/vendor/lib64/hw/consumerir.qcom.so).
//
// The vendor base only registers the HIDL instance
// android.hardware.ir@1.0::IConsumerIr/default, which talks to the legacy
// consumerir module and /dev/ir_spi. This binary does not reimplement the IR
// protocol: it registers the missing AIDL instance and forwards transmit and
// carrier frequency queries to the existing vendor module, just like the stock
// HIDL service does. All platform binder calls (service manager, thread pool,
// VINTF stability) are resolved at runtime from libbinder_ndk.so, so the
// binary can be built with the plain Android NDK.

#include <android/binder_ibinder.h>
#include <android/binder_parcel.h>
#include <android/binder_status.h>
#include <android/log.h>
#include <dlfcn.h>

#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

#define LOG_TAG "ir-bridge"

namespace {

constexpr const char kDescriptor[] = "android.hardware.ir.IConsumerIr";
constexpr const char kServiceName[] = "android.hardware.ir.IConsumerIr/default";
constexpr const char kInterfaceHash[] = "3e04aed366e96850c6164287eaf78a8e4ab071b0";
constexpr int32_t kInterfaceVersion = 1;

// getInterfaceVersion/getInterfaceHash transaction codes used by the
// Android 17 stable AIDL framework stubs.
constexpr transaction_code_t kTransactionGetInterfaceHash = 0x00fffffe;
constexpr transaction_code_t kTransactionGetInterfaceVersion = 0x00ffffff;

// Some libbinder_ndk calls needed by an AIDL service (service manager, thread
// pool, VINTF stability) are LLNDK/systemapi rather than public NDK exports,
// so the NDK stub library does not provide them. Resolve them from the
// libbinder_ndk.so that is loaded on the device at runtime.
struct PlatformBinderApi {
    binder_status_t (*addService)(AIBinder* binder, const char* instance) = nullptr;
    bool (*setThreadPoolMaxThreadCount)(uint32_t numThreads) = nullptr;
    void (*joinThreadPool)() = nullptr;
    void (*markVintfStability)(AIBinder* binder) = nullptr;
};

PlatformBinderApi gApi;

bool loadPlatformBinderApi() {
    void* handle = dlopen("libbinder_ndk.so", RTLD_NOW | RTLD_LOCAL);
    if (handle == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "dlopen(libbinder_ndk.so) failed: %s",
                            dlerror());
        return false;
    }
    auto load = [handle](const char* name, auto& fn) {
        void* sym = dlsym(handle, name);
        if (sym == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "missing symbol %s", name);
            return false;
        }
        fn = reinterpret_cast<decltype(fn)>(sym);
        return true;
    };
    if (!load("AServiceManager_addService", gApi.addService) ||
        !load("ABinderProcess_setThreadPoolMaxThreadCount",
              gApi.setThreadPoolMaxThreadCount) ||
        !load("ABinderProcess_joinThreadPool", gApi.joinThreadPool) ||
        !load("AIBinder_markVintfStability", gApi.markVintfStability)) {
        return false;
    }
    return true;
}

// Minimal ABI definitions from hardware/libhardware.h and
// hardware/consumerir.h (the NDK does not ship the legacy HAL headers).
struct hw_module_t;
struct hw_device_t;

struct hw_module_methods_t {
    int (*open)(const hw_module_t* module, const char* id, hw_device_t** device);
};

struct hw_module_t {
    uint32_t tag;
    uint16_t module_api_version;
    uint16_t hal_api_version;
    const char* id;
    const char* name;
    const char* author;
    hw_module_methods_t* methods;
    void* dso;
    uint64_t reserved[32 - 7];
};

struct hw_device_t {
    uint32_t tag;
    uint32_t version;
    hw_module_t* module;
    uint64_t reserved[12];
    int (*close)(hw_device_t* device);
};

struct consumerir_freq_range_t {
    int min;
    int max;
};

struct consumerir_device_t {
    hw_device_t common;
    int (*transmit)(consumerir_device_t* dev, int carrier_freq, const int pattern[],
                    int pattern_len);
    int (*get_num_carrier_freqs)(consumerir_device_t* dev);
    int (*get_carrier_freqs)(consumerir_device_t* dev, size_t len,
                             consumerir_freq_range_t* ranges);
    void* reserved[8 - 3];
};

constexpr const char kLegacyModulePath[] = "/vendor/lib64/hw/consumerir.qcom.so";
constexpr const char kLegacyModuleSymbol[] = "HMI";
constexpr const char kLegacyTransmitterId[] = "transmitter";

class LegacyConsumerIr {
  public:
    ~LegacyConsumerIr() {
        // Process-lifetime singleton; closing during static destruction could
        // race with the binder thread pool. The kernel closes the fds on exit.
    }

    bool open() {
        std::lock_guard<std::mutex> lock(mutex_);
        return openLocked();
    }

    int transmit(int32_t carrier_freq, const int32_t* pattern, int32_t pattern_len) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!openLocked()) {
            return -1;
        }
        return device_->transmit(device_, carrier_freq, pattern, pattern_len);
    }

    bool getCarrierFreqs(std::vector<consumerir_freq_range_t>& out) {
        std::lock_guard<std::mutex> lock(mutex_);
        out.clear();
        if (!openLocked()) {
            return false;
        }
        int count = device_->get_num_carrier_freqs(device_);
        if (count <= 0 || count > 256) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "legacy get_num_carrier_freqs returned %d", count);
            return false;
        }
        out.resize(static_cast<size_t>(count));
        int got = device_->get_carrier_freqs(device_, out.size(), out.data());
        if (got < 0) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "legacy get_carrier_freqs failed: %d", got);
            out.clear();
            return false;
        }
        if (got < count) {
            out.resize(static_cast<size_t>(got));
        }
        return true;
    }

  private:
    bool openLocked() {
        if (device_ != nullptr) {
            return true;
        }
        void* handle = dlopen(kLegacyModulePath, RTLD_NOW | RTLD_LOCAL);
        if (handle == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "dlopen(%s) failed: %s", kLegacyModulePath, dlerror());
            return false;
        }
        auto* module = static_cast<hw_module_t*>(dlsym(handle, kLegacyModuleSymbol));
        if (module == nullptr || module->methods == nullptr ||
            module->methods->open == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "%s has no usable %s module", kLegacyModulePath,
                                kLegacyModuleSymbol);
            dlclose(handle);
            return false;
        }
        hw_device_t* raw_device = nullptr;
        int rc = module->methods->open(module, kLegacyTransmitterId, &raw_device);
        if (rc != 0 || raw_device == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "consumerir open(\"%s\") failed: %d", kLegacyTransmitterId, rc);
            dlclose(handle);
            return false;
        }
        auto* device = reinterpret_cast<consumerir_device_t*>(raw_device);
        if (device->transmit == nullptr || device->get_num_carrier_freqs == nullptr ||
            device->get_carrier_freqs == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "consumerir module returned incomplete device");
            if (device->common.close != nullptr) {
                device->common.close(raw_device);
            }
            dlclose(handle);
            return false;
        }
        handle_ = handle;
        device_ = device;
        __android_log_print(ANDROID_LOG_INFO, LOG_TAG, "connected to %s", kLegacyModulePath);
        return true;
    }

    std::mutex mutex_;
    void* handle_ = nullptr;
    consumerir_device_t* device_ = nullptr;
};

LegacyConsumerIr gLegacy;

binder_status_t writeOkStatus(AParcel* out) {
    AStatus* status = AStatus_newOk();
    if (status == nullptr) {
        return STATUS_NO_MEMORY;
    }
    binder_status_t result = AParcel_writeStatusHeader(out, status);
    AStatus_delete(status);
    return result;
}

bool writeInt32(AParcel* out, int32_t value) {
    return AParcel_writeInt32(out, value) == STATUS_OK;
}

// Java Parcel.writeTypedArray(ConsumerIrFreqRange[], ...) layout:
//   int32 count
//   for each element:
//     int32 1 (non-null)
//     int32 12 (parcelable size written by ConsumerIrFreqRange.writeToParcel)
//     int32 minHz
//     int32 maxHz
bool writeCarrierFreqs(AParcel* out, const std::vector<consumerir_freq_range_t>& ranges) {
    if (writeOkStatus(out) != STATUS_OK) {
        return false;
    }
    if (!writeInt32(out, static_cast<int32_t>(ranges.size()))) {
        return false;
    }
    for (const auto& range : ranges) {
        if (!writeInt32(out, 1) || !writeInt32(out, 12) || !writeInt32(out, range.min) ||
            !writeInt32(out, range.max)) {
            return false;
        }
    }
    return true;
}

binder_status_t onTransact(AIBinder* /*binder*/, transaction_code_t code, const AParcel* in,
                           AParcel* out) {
    if (code == FIRST_CALL_TRANSACTION + 0 /* getCarrierFreqs */) {
        std::vector<consumerir_freq_range_t> ranges;
        if (!gLegacy.getCarrierFreqs(ranges)) {
            ranges.clear();
        }
        if (!writeCarrierFreqs(out, ranges)) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "getCarrierFreqs: failed to write reply");
            return STATUS_BAD_VALUE;
        }
        __android_log_print(ANDROID_LOG_INFO, LOG_TAG,
                            "getCarrierFreqs -> %zu range(s)", ranges.size());
        return STATUS_OK;
    }

    if (code == FIRST_CALL_TRANSACTION + 1 /* transmit */) {
        int32_t carrier_freq = 0;
        if (AParcel_readInt32(in, &carrier_freq) != STATUS_OK) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "transmit: failed to read carrier frequency");
            return STATUS_BAD_VALUE;
        }
        int32_t pattern_len = 0;
        if (AParcel_readInt32(in, &pattern_len) != STATUS_OK || pattern_len < 0 ||
            pattern_len > (1 << 20)) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "transmit: invalid pattern length %d", pattern_len);
            return writeOkStatus(out);
        }
        std::vector<int32_t> pattern(static_cast<size_t>(pattern_len));
        for (int32_t i = 0; i < pattern_len; ++i) {
            if (AParcel_readInt32(in, &pattern[static_cast<size_t>(i)]) != STATUS_OK) {
                __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                    "transmit: failed to read pattern element %d", i);
                return STATUS_BAD_VALUE;
            }
        }
        int rc = -1;
        if (pattern_len > 0) {
            rc = gLegacy.transmit(carrier_freq, pattern.data(), pattern_len);
        }
        if (rc == 0) {
            __android_log_print(ANDROID_LOG_INFO, LOG_TAG,
                                "transmit: carrier=%d pattern_len=%d -> ok", carrier_freq,
                                pattern_len);
        } else {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "transmit: carrier=%d pattern_len=%d -> error %d", carrier_freq,
                                pattern_len, rc);
        }
        binder_status_t status = writeOkStatus(out);
        if (status != STATUS_OK) {
            return status;
        }
        return STATUS_OK;
    }

    if (code == kTransactionGetInterfaceVersion) {
        binder_status_t status = writeOkStatus(out);
        if (status != STATUS_OK) {
            return status;
        }
        return AParcel_writeInt32(out, kInterfaceVersion);
    }

    if (code == kTransactionGetInterfaceHash) {
        binder_status_t status = writeOkStatus(out);
        if (status != STATUS_OK) {
            return status;
        }
        return AParcel_writeString(out, kInterfaceHash,
                                   static_cast<int32_t>(std::strlen(kInterfaceHash)));
    }

    return STATUS_UNKNOWN_TRANSACTION;
}

void* onBinderCreate(void* args) {
    return args;
}

void onBinderDestroy(void* /*userData*/) {}

}  // namespace

int main() {
    if (!loadPlatformBinderApi()) {
        return 1;
    }

    gLegacy.open();

    AIBinder_Class* clazz =
            AIBinder_Class_define(kDescriptor, onBinderCreate, onBinderDestroy, onTransact);
    if (clazz == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "AIBinder_Class_define failed");
        return 1;
    }
    AIBinder* bridge = AIBinder_new(clazz, nullptr);
    if (bridge == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "AIBinder_new failed");
        return 1;
    }
    gApi.markVintfStability(bridge);

    binder_status_t status = gApi.addService(bridge, kServiceName);
    if (status != STATUS_OK) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "AServiceManager_addService(%s) failed: %d", kServiceName, status);
        return 1;
    }
    __android_log_print(ANDROID_LOG_INFO, LOG_TAG, "registered %s", kServiceName);

    gApi.setThreadPoolMaxThreadCount(0);
    gApi.joinThreadPool();
    return 0;
}
