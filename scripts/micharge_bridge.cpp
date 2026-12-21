// SPDX-License-Identifier: Apache-2.0
//
// marble micharge-bridge: exposes the Android 17 AIDL
// vendor.xiaomi.hardware.micharge.IMiCharge/default HAL on top of the stock
// marble (POCO F5) charging sysfs interface.
//
// The Android 17 donor framework (miui.util.IMiCharge) first looks for the
// AIDL IMiCharge/default service. The base vendor only provides the HIDL
// vendor.xiaomi.hardware.micharge@1.0::IMiCharge/default service, so all
// clients fall back to HIDL; the new AIDL-only battery/Type-C common-info
// methods have no HIDL fallback at all and SELinux does not let platform_app
// reach the HIDL HW service.
//
// This bridge registers the AIDL interface and implements the same sysfs
// reads/writes as the stock HIDL service (the marble base vendor blobs report
// Android 12 and use the qcom-battery/power_supply nodes). The AIDL-only
// common-info methods are mapped to the equivalent marble nodes:
//   ChargeCounter/getRawChargeCounter -> /sys/class/qcom-battery/fg1_rm
//   getRawChargeFull                  -> /sys/class/power_supply/battery/charge_full
// Generic get/set paths also fall back to /sys/class/power_supply/battery/
// when the qcom-battery node is absent (e.g. charge_full_design).

#include <android/binder_ibinder.h>
#include <android/binder_parcel.h>
#include <android/binder_status.h>
#include <android/log.h>

#include <dlfcn.h>
#include <fcntl.h>
#include <sys/system_properties.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

#define LOG_TAG "micharge-bridge"

namespace {

constexpr const char kDescriptor[] = "vendor.xiaomi.hardware.micharge.IMiCharge";
constexpr const char kServiceName[] = "vendor.xiaomi.hardware.micharge.IMiCharge/default";
constexpr const char kInterfaceHash[] = "f8886a701012d522ea9977256f52b3c47596963d";
constexpr int32_t kInterfaceVersion = 2;

constexpr transaction_code_t kTransactionGetInterfaceHash = 0x00fffffe;
constexpr transaction_code_t kTransactionGetInterfaceVersion = 0x00ffffff;

// AIDL transaction codes used by miui.util.IMiCharge.
enum : transaction_code_t {
    kGetBatteryAuthentic = 0x01,
    kGetBatteryCapacity = 0x02,
    kGetBatteryChargeFull = 0x03,
    kGetBatteryChargeType = 0x04,
    kGetBatteryCycleCount = 0x05,
    kGetBatteryIbat = 0x06,
    kGetBatteryResistance = 0x07,
    kGetBatterySoh = 0x08,
    kGetBatteryTbat = 0x09,
    kGetBatteryThermaLevel = 0x0a,
    kGetBatteryVbat = 0x0b,
    kGetBtTransferStartState = 0x0c,
    kGetCarChargingType = 0x0d,
    kGetChargingPowerMax = 0x0e,
    kGetCoolModeState = 0x0f,
    kGetFastChargeModeStatus = 0x10,
    kGetInputSuspendState = 0x11,
    kGetMiChargePath = 0x12,
    kGetNightChargingState = 0x13,
    kGetPSValue = 0x14,
    kGetPdApdoMax = 0x15,
    kGetPdAuthentication = 0x16,
    kGetQuickChargeType = 0x17,
    kGetSBState = 0x18,
    kGetSocDecimal = 0x19,
    kGetSocDecimalRate = 0x1a,
    kGetTxAdapt = 0x1b,
    kGetUsbCurrent = 0x1c,
    kGetUsbVoltage = 0x1d,
    kGetWirelessChargingStatus = 0x1e,
    kGetWirelessFwStatus = 0x1f,
    kGetWirelessReverseStatus = 0x20,
    kIsBatteryLifeFunctionSupported = 0x21,
    kIsDPConnected = 0x22,
    kIsFunctionSupported = 0x23,
    kIsUSB32 = 0x24,
    kIsWirelessChargingSupported = 0x25,
    kIsWiressFwUpdateSupported = 0x26,
    kSetBtState = 0x27,
    kSetBtTransferStartState = 0x28,
    kSetCoolModeState = 0x29,
    kSetInputSuspendState = 0x2a,
    kSetMiChargePath = 0x2b,
    kSetNightChargingState = 0x2c,
    kSetRxCr = 0x2d,
    kSetSBState = 0x2e,
    kSetSmCountReset = 0x2f,
    kSetUpdateWirelessFw = 0x30,
    kSetWirelessChargingEnabled = 0x31,
    kSetWlsTxSpeed = 0x32,
    kGetTypeCCommonInfo = 0x33,
    kSetTypeCCommonInfo = 0x34,
    kGetChargeCommonInfo = 0x35,
    kSetChargeCommonInfo = 0x36,
    kGetBatteryCommonInfo = 0x37,
    kSetBatteryCommonInfo = 0x38,
};

constexpr const char kQcomBattery[] = "/sys/class/qcom-battery/";
constexpr const char kPowerBattery[] = "/sys/class/power_supply/battery/";
constexpr const char kPowerUsb[] = "/sys/class/power_supply/usb/";
constexpr const char kPowerWireless[] = "/sys/class/power_supply/wireless/";
constexpr const char kUsbSuperSpeed[] =
        "/sys/devices/platform/soc/a600000.ssusb/super_speed";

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

bool nodeExists(const std::string& path) {
    return access(path.c_str(), F_OK) == 0;
}

std::string readFile(const std::string& path) {
    FILE* f = fopen(path.c_str(), "re");
    if (f == nullptr) {
        return std::string();
    }
    std::string out;
    char buf[512];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
        out.append(buf, n);
        if (out.size() >= 4096) {
            break;
        }
    }
    fclose(f);
    // The stock HIDL helper appends a newline after every line and strips the
    // final separator. Sysfs nodes are single-line, so strip one trailing LF.
    if (!out.empty() && out.back() == '\n') {
        out.pop_back();
    }
    if (!out.empty() && out.back() == '\r') {
        out.pop_back();
    }
    return out;
}

int writeFile(const std::string& path, const std::string& value) {
    int fd = open(path.c_str(), O_RDWR | O_NONBLOCK);
    if (fd < 0) {
        return -1;
    }
    ssize_t written = write(fd, value.data(), value.size());
    close(fd);
    if (written != static_cast<ssize_t>(value.size())) {
        return -1;
    }
    return 0;
}

std::string getProperty(const char* name) {
    char value[PROP_VALUE_MAX] = {0};
    int len = __system_property_get(name, value);
    if (len <= 0) {
        return std::string();
    }
    return std::string(value, static_cast<size_t>(len));
}

// Reads a generic MiCharge node, preferring qcom-battery as the stock HIDL
// service does on marble, then falling back to power_supply/battery.
std::string readNode(const std::string& name) {
    if (name.empty() || name.find('/') != std::string::npos) {
        return std::string();
    }
    std::string path = std::string(kQcomBattery) + name;
    if (nodeExists(path)) {
        return readFile(path);
    }
    path = std::string(kPowerBattery) + name;
    if (nodeExists(path)) {
        return readFile(path);
    }
    return std::string();
}

int writeNode(const std::string& name, const std::string& value) {
    if (name.empty() || name.find('/') != std::string::npos) {
        return -1;
    }
    std::string path = std::string(kQcomBattery) + name;
    if (nodeExists(path)) {
        return writeFile(path, value);
    }
    path = std::string(kPowerBattery) + name;
    if (nodeExists(path)) {
        return writeFile(path, value);
    }
    return -1;
}

bool readNodeEquals(const std::string& path, const char* expected) {
    if (!nodeExists(path)) {
        return false;
    }
    return readFile(path) == expected;
}

std::string getQuickChargeType() {
    const std::string qcomPath = std::string(kQcomBattery) + "quick_charge_type";
    if (nodeExists(qcomPath)) {
        return readFile(qcomPath);
    }
    const std::string usbPath = std::string(kPowerUsb) + "quick_charge_type";
    if (nodeExists(usbPath)) {
        return readFile(usbPath);
    }
    return std::string();
}

bool isBatteryLifeFunctionSupported() {
    if (!nodeExists(std::string(kQcomBattery) + "soh")) {
        return false;
    }
    const std::string platform = getProperty("ro.board.platform");
    if (platform == "msmnile" || platform == "sm6150" || platform == "lito") {
        return false;
    }
    return true;
}

bool isWirelessChargingSupported() {
    if (!nodeExists(std::string(kQcomBattery) + "reverse_chg_mode")) {
        return false;
    }
    const std::string device = getProperty("ro.product.device");
    if (device == "enuma" || device == "elish" || device == "nabu" || device == "dagu") {
        return false;
    }
    return true;
}

std::string getBatteryCommonInfo(const std::string& event) {
    if (event == "ChargeCounter" || event == "getRawChargeCounter") {
        std::string value = readFile(std::string(kQcomBattery) + "fg1_rm");
        if (!value.empty()) {
            return value;
        }
        return readFile(std::string(kPowerBattery) + "charge_counter");
    }
    if (event == "getRawChargeFull") {
        std::string value = readFile(std::string(kPowerBattery) + "charge_full");
        if (!value.empty()) {
            return value;
        }
        return readFile(std::string(kQcomBattery) + "fg1_fcc");
    }
    return readNode(event);
}

int setBatteryCommonInfo(const std::string& event, const std::string& value) {
    if (event == "getRawChargeFull" || event == "getRawChargeCounter" ||
        event == "ChargeCounter") {
        return -1;
    }
    return writeNode(event, value);
}

int setChargeCommonInfo(const std::string& event, const std::string& value) {
    if (event == "callAiChargePrediction") {
        return -1;
    }
    return writeNode(event, value);
}

// ---- AIDL parcel helpers ----

bool readAidlString(const AParcel* in, std::string* out) {
    out->clear();
    auto allocator = [](void* data, int32_t length, char** buffer) -> bool {
        auto* str = static_cast<std::string*>(data);
        if (length < 0) {
            str->clear();
            return true;
        }
        if (length == 0) {
            str->clear();
            *buffer = nullptr;
            return true;
        }
        str->resize(static_cast<size_t>(length));
        *buffer = &(*str)[0];
        return true;
    };
    binder_status_t status = AParcel_readString(in, out, allocator);
    if (status != STATUS_OK) {
        return false;
    }
    // AParcel_readString allocates room for a trailing NUL; drop it if present.
    if (!out->empty() && out->back() == '\0') {
        out->pop_back();
    }
    return true;
}

binder_status_t writeOkStatus(AParcel* out) {
    AStatus* status = AStatus_newOk();
    if (status == nullptr) {
        return STATUS_NO_MEMORY;
    }
    binder_status_t result = AParcel_writeStatusHeader(out, status);
    AStatus_delete(status);
    return result;
}

binder_status_t replyString(AParcel* out, const std::string& value) {
    binder_status_t status = writeOkStatus(out);
    if (status != STATUS_OK) {
        return status;
    }
    return AParcel_writeString(out, value.c_str(), static_cast<int32_t>(value.size()));
}

binder_status_t replyInt(AParcel* out, int32_t value) {
    binder_status_t status = writeOkStatus(out);
    if (status != STATUS_OK) {
        return status;
    }
    return AParcel_writeInt32(out, value);
}

binder_status_t replyBool(AParcel* out, bool value) {
    // AIDL booleans are encoded as 32-bit integers in a Parcel. The framework
    // manual helper reads them with Parcel.readInt().
    return replyInt(out, value ? 1 : 0);
}

binder_status_t onTransact(AIBinder* /*binder*/, transaction_code_t code, const AParcel* in,
                           AParcel* out) {
    auto replyStringValue = [&](const std::string& value) { return replyString(out, value); };
    auto replySetResult = [&](int result) { return replyInt(out, result); };

    if (code == kTransactionGetInterfaceVersion) {
        return replyInt(out, kInterfaceVersion);
    }
    if (code == kTransactionGetInterfaceHash) {
        return replyString(out, kInterfaceHash);
    }

    switch (code) {
        case kGetBatteryAuthentic:
            return replyStringValue(readNode("authentic"));
        case kGetBatteryCapacity:
            return replyStringValue(readFile(std::string(kPowerBattery) + "capacity"));
        case kGetBatteryChargeFull:
            return replyStringValue(readFile(std::string(kPowerBattery) + "charge_full"));
        case kGetBatteryChargeType:
            return replyStringValue(readNode("real_type"));
        case kGetBatteryCycleCount:
            return replyStringValue(readFile(std::string(kPowerBattery) + "cycle_count"));
        case kGetBatteryIbat:
            return replyStringValue(readFile(std::string(kPowerBattery) + "current_now"));
        case kGetBatteryResistance:
            return replyStringValue(readNode("resistance"));
        case kGetBatterySoh:
            return replyStringValue(readNode("soh"));
        case kGetBatteryTbat:
            return replyStringValue(readFile(std::string(kPowerBattery) + "temp"));
        case kGetBatteryThermaLevel:
            return replyStringValue(
                    readFile(std::string(kPowerBattery) + "charge_control_limit"));
        case kGetBatteryVbat:
            return replyStringValue(readFile(std::string(kPowerBattery) + "voltage_now"));
        case kGetBtTransferStartState:
            return replyStringValue(readNode("bt_transfer_start"));
        case kGetCarChargingType:
            return replyStringValue(readNode("wls_car_adapter"));
        case kGetChargingPowerMax:
            return replyStringValue(readNode("power_max"));
        case kGetCoolModeState:
            return replyStringValue(readNode("cool_mode"));
        case kGetFastChargeModeStatus:
            return replyStringValue(readNode("fastchg_mode"));
        case kGetInputSuspendState:
            return replyStringValue(readNode("input_suspend"));
        case kGetMiChargePath: {
            std::string name;
            if (!readAidlString(in, &name)) {
                return STATUS_BAD_VALUE;
            }
            return replyStringValue(readNode(name));
        }
        case kGetNightChargingState:
            return replyStringValue(readNode("night_charging"));
        case kGetPSValue:
            return replyStringValue(readFile(std::string(kPowerWireless) + "reverse_pen_soc"));
        case kGetPdApdoMax:
            return replyStringValue(readNode("apdo_max"));
        case kGetPdAuthentication:
            return replyStringValue(readNode("pd_verifed"));
        case kGetQuickChargeType:
            return replyStringValue(getQuickChargeType());
        case kGetSBState:
            return replyStringValue(readNode("smart_batt"));
        case kGetSocDecimal:
            return replyStringValue(readNode("soc_decimal"));
        case kGetSocDecimalRate:
            return replyStringValue(readNode("soc_decimal_rate"));
        case kGetTxAdapt:
            return replyStringValue(readFile(std::string(kPowerWireless) + "tx_adapter"));
        case kGetUsbCurrent:
            return replyStringValue(readFile(std::string(kPowerUsb) + "current_now"));
        case kGetUsbVoltage:
            return replyStringValue(readFile(std::string(kPowerUsb) + "voltage_now"));
        case kGetWirelessChargingStatus:
            return replyStringValue(readNode("reverse_chg_mode"));
        case kGetWirelessFwStatus:
            return replyStringValue(readNode("wls_fw_state"));
        case kGetWirelessReverseStatus:
            return replyStringValue(readNode("reverse_chg_mode"));
        case kIsBatteryLifeFunctionSupported:
            return replyBool(out, isBatteryLifeFunctionSupported());
        case kIsDPConnected:
            return replyBool(out, readNodeEquals(std::string(kQcomBattery) + "has_dp", "1"));
        case kIsFunctionSupported: {
            std::string name;
            if (!readAidlString(in, &name)) {
                return STATUS_BAD_VALUE;
            }
            bool supported = !name.empty() && name.find('/') == std::string::npos &&
                             (nodeExists(std::string(kQcomBattery) + name) ||
                              nodeExists(std::string(kPowerBattery) + name));
            return replyBool(out, supported);
        }
        case kIsUSB32:
            return replyBool(out, readNodeEquals(kUsbSuperSpeed, "true"));
        case kIsWirelessChargingSupported:
            return replyBool(out, isWirelessChargingSupported());
        case kIsWiressFwUpdateSupported:
            return replyBool(out, nodeExists(std::string(kQcomBattery) + "wls_fw_state"));
        case kSetBtState:
        case kSetBtTransferStartState:
        case kSetCoolModeState:
        case kSetInputSuspendState:
        case kSetNightChargingState:
        case kSetRxCr:
        case kSetSBState:
        case kSetUpdateWirelessFw:
        case kSetWlsTxSpeed:
        case kSetSmCountReset: {
            std::string value;
            if (!readAidlString(in, &value)) {
                return STATUS_BAD_VALUE;
            }
            const char* node = "bt_state";
            if (code == kSetBtTransferStartState) node = "bt_transfer_start";
            else if (code == kSetCoolModeState) node = "cool_mode";
            else if (code == kSetInputSuspendState) node = "input_suspend";
            else if (code == kSetNightChargingState) node = "night_charging";
            else if (code == kSetRxCr) node = "rx_cr";
            else if (code == kSetSBState) node = "smart_batt";
            else if (code == kSetUpdateWirelessFw) node = "wireless_chip_fw";
            else if (code == kSetWlsTxSpeed) node = "wls_tx_speed";
            else if (code == kSetSmCountReset) node = "shipmode_count_reset";
            return replySetResult(writeNode(node, value));
        }
        case kSetMiChargePath: {
            std::string name;
            std::string value;
            if (!readAidlString(in, &name) || !readAidlString(in, &value)) {
                return STATUS_BAD_VALUE;
            }
            return replySetResult(writeNode(name, value));
        }
        case kSetWirelessChargingEnabled: {
            bool enabled = false;
            if (AParcel_readBool(in, &enabled) != STATUS_OK) {
                return STATUS_BAD_VALUE;
            }
            return replySetResult(writeNode("reverse_chg_mode", enabled ? "1" : "0"));
        }
        case kGetTypeCCommonInfo: {
            std::string event;
            if (!readAidlString(in, &event)) {
                return STATUS_BAD_VALUE;
            }
            return replyStringValue(readNode(event));
        }
        case kSetTypeCCommonInfo: {
            std::string event;
            std::string value;
            if (!readAidlString(in, &event) || !readAidlString(in, &value)) {
                return STATUS_BAD_VALUE;
            }
            return replySetResult(writeNode(event, value));
        }
        case kGetChargeCommonInfo: {
            std::string event;
            if (!readAidlString(in, &event)) {
                return STATUS_BAD_VALUE;
            }
            return replyStringValue(readNode(event));
        }
        case kSetChargeCommonInfo: {
            std::string event;
            std::string value;
            if (!readAidlString(in, &event) || !readAidlString(in, &value)) {
                return STATUS_BAD_VALUE;
            }
            return replySetResult(setChargeCommonInfo(event, value));
        }
        case kGetBatteryCommonInfo: {
            std::string event;
            if (!readAidlString(in, &event)) {
                return STATUS_BAD_VALUE;
            }
            return replyStringValue(getBatteryCommonInfo(event));
        }
        case kSetBatteryCommonInfo: {
            std::string event;
            std::string value;
            if (!readAidlString(in, &event) || !readAidlString(in, &value)) {
                return STATUS_BAD_VALUE;
            }
            return replySetResult(setBatteryCommonInfo(event, value));
        }
        default:
            return STATUS_UNKNOWN_TRANSACTION;
    }
}

void* onBinderCreate(void* args) {
    return args;
}

void onBinderDestroy(void* /*userData*/) {}

int runSelfTest() {
    auto show = [](const char* name, const std::string& value) {
        printf("%s=%s\n", name, value.c_str());
    };
    show("platform", getProperty("ro.board.platform"));
    show("battery_authentic", readNode("authentic"));
    show("battery_capacity", readFile(std::string(kPowerBattery) + "capacity"));
    show("battery_charge_full", readFile(std::string(kPowerBattery) + "charge_full"));
    show("battery_charge_type", readNode("real_type"));
    show("battery_cycle_count", readFile(std::string(kPowerBattery) + "cycle_count"));
    show("battery_soh", readNode("soh"));
    show("battery_vbat", readFile(std::string(kPowerBattery) + "voltage_now"));
    show("battery_tbat", readFile(std::string(kPowerBattery) + "temp"));
    show("quick_charge_type", getQuickChargeType());
    show("charge_full_design", readNode("charge_full_design"));
    show("battery_common_ChargeCounter", getBatteryCommonInfo("ChargeCounter"));
    show("battery_common_getRawChargeFull", getBatteryCommonInfo("getRawChargeFull"));
    show("isBatteryLifeFunctionSupported", isBatteryLifeFunctionSupported() ? "1" : "0");
    show("isFunctionSupported_smart_batt", nodeExists(std::string(kQcomBattery) + "smart_batt") ||
                                                       nodeExists(std::string(kPowerBattery) + "smart_batt")
                                               ? "1"
                                               : "0");
    show("isWirelessChargingSupported", isWirelessChargingSupported() ? "1" : "0");
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc > 1 && std::strcmp(argv[1], "--selftest") == 0) {
        return runSelfTest();
    }
    if (!loadPlatformBinderApi()) {
        return 1;
    }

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
