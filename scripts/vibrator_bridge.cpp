// SPDX-License-Identifier: Apache-2.0
//
// marble vibrator-bridge: exposes android.hardware.vibrator.IVibrator/default
// by transparently forwarding AIDL binder transactions to the stock Xiaomi
// vendor HAL instance android.hardware.vibrator.IVibrator/vibratorfeature.
//
// The Android 17 framework only looks for the AIDL HAL default instance, while
// the marble base vendor (Android 12 blobs) registers the Xiaomi instance
// name. This binary does not reimplement the vibrator HAL; it only adds the
// standard AIDL instance name expected by the framework and proxies every
// transaction (including the AIDL interface version/hash meta transactions,
// binder callbacks and file descriptors) to the real vendor HAL.

#include <android/binder_ibinder.h>
#include <android/binder_parcel.h>
#include <android/binder_status.h>
#include <android/log.h>
#include <dlfcn.h>

#include <cstdint>
#include <mutex>

#define LOG_TAG "vibrator-bridge"

namespace {

// Some libbinder_ndk calls needed by an AIDL service (service manager, thread
// pool, VINTF stability) are LLNDK/systemapi rather than public NDK exports,
// so the NDK stub library does not provide them. Resolve them from the
// libbinder_ndk.so that is loaded on the device at runtime.
struct PlatformBinderApi {
    binder_status_t (*addService)(AIBinder* binder, const char* instance) = nullptr;
    AIBinder* (*checkService)(const char* instance) = nullptr;
    AIBinder* (*waitForService)(const char* instance) = nullptr;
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
        !load("AServiceManager_checkService", gApi.checkService) ||
        !load("AServiceManager_waitForService", gApi.waitForService) ||
        !load("ABinderProcess_setThreadPoolMaxThreadCount",
              gApi.setThreadPoolMaxThreadCount) ||
        !load("ABinderProcess_joinThreadPool", gApi.joinThreadPool) ||
        !load("AIBinder_markVintfStability", gApi.markVintfStability)) {
        return false;
    }
    return true;
}

constexpr const char kDescriptor[] = "android.hardware.vibrator.IVibrator";
constexpr const char kBackendName[] = "android.hardware.vibrator.IVibrator/vibratorfeature";
constexpr const char kBridgeName[] = "android.hardware.vibrator.IVibrator/default";

struct BridgeState {
    std::mutex mutex;
    AIBinder_Class* clazz = nullptr;
    AIBinder* backend = nullptr;  // owned strong reference, protected by mutex
};

void* onBinderCreate(void* args) {
    return args;
}

void onBinderDestroy(void* /*userData*/) {}

AIBinder* acquireBackend(BridgeState* state) {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (state->backend != nullptr && !AIBinder_isAlive(state->backend)) {
        __android_log_print(ANDROID_LOG_WARN, LOG_TAG, "backend %s died", kBackendName);
        AIBinder_decStrong(state->backend);
        state->backend = nullptr;
    }
    if (state->backend == nullptr) {
        AIBinder* backend = gApi.checkService(kBackendName);
        if (backend == nullptr) {
            return nullptr;
        }
        if (!AIBinder_associateClass(backend, state->clazz)) {
            // A remote binder may already carry the same generated class;
            // that is fine as long as it has a class with our descriptor.
            const AIBinder_Class* existing = AIBinder_getClass(backend);
            if (existing == nullptr) {
                __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                    "cannot associate AIDL class with backend");
                AIBinder_decStrong(backend);
                return nullptr;
            }
        }
        state->backend = backend;
        __android_log_print(ANDROID_LOG_INFO, LOG_TAG, "connected to %s", kBackendName);
    }
    AIBinder_incStrong(state->backend);
    return state->backend;
}

void releaseBackend(AIBinder* backend) {
    if (backend != nullptr) {
        AIBinder_decStrong(backend);
    }
}

binder_status_t onTransact(AIBinder* binder, transaction_code_t code, const AParcel* in,
                           AParcel* out) {
    BridgeState* state = static_cast<BridgeState*>(AIBinder_getUserData(binder));
    if (state == nullptr) {
        return STATUS_UNEXPECTED_NULL;
    }

    AIBinder* backend = acquireBackend(state);
    if (backend == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "transaction %u: backend %s unavailable", code, kBackendName);
        return STATUS_DEAD_OBJECT;
    }

    // Rebuild a proper outgoing AIDL parcel for the stock HAL: prepareTransaction
    // writes the binder request header + interface token (descriptor), then the
    // original argument bytes (starting after the incoming token) are appended.
    AParcel* fwdIn = nullptr;
    binder_status_t status = AIBinder_prepareTransaction(backend, &fwdIn);
    if (status != STATUS_OK) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "transaction %u: prepareTransaction failed: %d", code, status);
        releaseBackend(backend);
        return status;
    }

    const int32_t inPos = AParcel_getDataPosition(in);
    const int32_t inSize = AParcel_getDataSize(in);
    if (inSize > inPos) {
        status = AParcel_appendFrom(in, fwdIn, inPos, inSize - inPos);
        if (status != STATUS_OK) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "transaction %u: copying input failed: %d", code, status);
            AParcel_delete(fwdIn);
            releaseBackend(backend);
            return status;
        }
    }

    AParcel* fwdOut = nullptr;
    status = AIBinder_transact(backend, code, &fwdIn, &fwdOut, 0);
    // AIBinder_transact takes ownership of fwdIn (also on error).
    if (status != STATUS_OK) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "transaction %u: backend transact failed: %d", code, status);
        releaseBackend(backend);
        return status;
    }

    if (fwdOut != nullptr) {
        const int32_t outSize = AParcel_getDataSize(fwdOut);
        if (outSize > 0) {
            status = AParcel_appendFrom(fwdOut, out, 0, outSize);
        }
        AParcel_delete(fwdOut);
        if (status != STATUS_OK) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "transaction %u: copying reply failed: %d", code, status);
            releaseBackend(backend);
            return status;
        }
    }

    releaseBackend(backend);
    return STATUS_OK;
}

}  // namespace

int main() {
    if (!loadPlatformBinderApi()) {
        return 1;
    }

    BridgeState state;
    AIBinder_Class* clazz = AIBinder_Class_define(
            kDescriptor, onBinderCreate, onBinderDestroy, onTransact);
    if (clazz == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "AIBinder_Class_define failed");
        return 1;
    }
    state.clazz = clazz;

    __android_log_print(ANDROID_LOG_INFO, LOG_TAG, "waiting for %s", kBackendName);
    AIBinder* backend = gApi.waitForService(kBackendName);
    if (backend == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "backend %s not available",
                            kBackendName);
        return 1;
    }
    if (!AIBinder_associateClass(backend, clazz)) {
        const AIBinder_Class* existing = AIBinder_getClass(backend);
        if (existing == nullptr) {
            __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                                "cannot associate AIDL class with backend");
            AIBinder_decStrong(backend);
            return 1;
        }
    }
    state.backend = backend;

    AIBinder* bridge = AIBinder_new(clazz, &state);
    if (bridge == nullptr) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, "AIBinder_new failed");
        return 1;
    }
    gApi.markVintfStability(bridge);

    binder_status_t status = gApi.addService(bridge, kBridgeName);
    if (status != STATUS_OK) {
        __android_log_print(ANDROID_LOG_ERROR, LOG_TAG,
                            "AServiceManager_addService(%s) failed: %d", kBridgeName, status);
        return 1;
    }
    __android_log_print(ANDROID_LOG_INFO, LOG_TAG, "registered %s -> %s", kBridgeName,
                        kBackendName);

    gApi.setThreadPoolMaxThreadCount(0);
    gApi.joinThreadPool();
    return 0;
}
