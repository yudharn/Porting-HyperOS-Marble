<p align="center">
  <img src="docs/banner.jpg" alt="HyperOS Port for POCO F5 (marble): donor HyperOS + marble base ROM -> flashable port.zip" width="100%">
</p>

<p align="center">
  <a href="https://github.com/yudharn/Porting-HyperOS-Marble/stargazers"><img src="docs/badges/stars.svg" alt="GitHub stars"></a>
  <a href="https://github.com/yudharn/Porting-HyperOS-Marble/forks"><img src="docs/badges/forks.svg" alt="GitHub forks"></a>
  <img src="docs/badges/hyperos.svg" alt="Supported donors: HyperOS 3 and 4">
  <img src="docs/badges/android.svg" alt="Supported donor Android versions: 16 and 17">
</p>

# HyperOS Port for POCO F5 (marble)

This repo is a GitHub Actions workflow that quick-ports HyperOS from other Xiaomi phones to the POCO F5 (marble). Everything runs on GitHub's runners, so you don't need a beefy PC or a Linux box at home. You paste the ROM links, hit Run, wait about 30 minutes, and download the zip.

The output is a zip you can install straight from OrangeFox. Its contents and layout follow the xiaomi.eu ROM on purpose.

> **This is still a TEST build.** The workflow runs and the zip gets built, but porting across Android versions always carries a risk of bootloops or broken features. Back up anything important first, and make sure you know how to get back to your previous ROM.

### Before you start

- A POCO F5 (marble) with an unlocked bootloader and a working custom recovery (OrangeFox or TWRP).
- A base ROM whose firmware anti-rollback is not older than the phone's (`fastboot getvar anti`).
- A way back: the official marble fastboot ROM (MiFlash) or a full backup, in case the port does not boot.

## How it works

In short, the ported ROM is put together from two ROMs:

- **Base (marble):** the xiaomi.eu marble ROM. Everything tied to the hardware comes from here: firmware, `vendor`, `odm`, `vendor_dlkm`, `vendor_boot`, `dtbo` (the bundled Linux 6.6 kernel/modules from `prebuilts/kernel66` are overlaid on top when enabled).
- **Donor:** HyperOS from another phone, e.g. the REDMI K90 (annibale) on Android 17. The UI and the system come from here: `system`, `system_ext`, `product`, `mi_ext`.

After merging them, `scripts/port.sh` patches the parts that usually stop a port from booting:

- **Props:** build.prop is adjusted for marble (codename, model, density, and the audio/bluetooth/etc. props from the base). The donor-chosen `persist.sys.computility.cpulevel` and `persist.sys.computility.gpulevel` are always kept: `prop_merge.py` never replaces or adds them, and `props_effective` never drops them from a donor partition.
- **Fingerprint props (from [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build)):** the donor fingerprint-on-display flags, coordinates and target area are stripped from the ported donor `system`, `system_ext`, `product` and `mi_ext` build.props, so marble's stock vendor fingerprint settings win.
- **Device files:** `device_features`, `displayconfig`, the device overlays and MiuiCamera are taken from marble, not the donor (the camera is then replaced by the `camera_apk_url` input, see **Gallery, Editor and Camera from URL** below). The camera's privileged-permission allowlist from marble is copied along with it, otherwise system_server can refuse to boot.
- **More pieces from marble** (the same list [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) uses): the framework, MIUI framework, Settings, biometric and telephony overlays, which carry the brightness range, camera cutout, rounded corners and fingerprint sensor position, plus the face unlock app. MiSound is kept from the donor (it is not in the default `REPLACE_FROM_BASE` list; add `misound` to that env to use the base one again).
- **1000NitsUnlock (marble panel fix, always on):** the two `mdss_dsi_m16t_*_dsc_vid_mi.xml` panel XMLs from `1000NitsUnlock-v0.2.zip` (bubyldian) are bundled under `devices/marble/vendor/etc/` and copied over the base vendor tree, instead of shipping a Magisk module. `scripts/nits_unlock_fix.py` verifies the modded brightness limits (`maxBrightnessEnable=0`, `PanelMaxDbv=4095`, `ManualMaxBl=8191`, `maxBL=8191`, `typicalBrightness=500`, `startBrightness=408`, `brightnessStep=1.5`) and ensures both files get the `vendor_configs_file` `fs_config`/SELinux labels, including the runtime `vendor_file_contexts`. No Magisk or KernelSU module is needed on the phone.
- **Hardware video codecs (HWCodecFix v1.7, always on):** a cross-version port replaces the donor vendor with marble's stock vendor, so the framework requested the donor's `ro.media.xml_variant.codecs` / `codecs_performance` XML variant(s) (for example `_canoe_sku3`, `_anorak`) in `/vendor/etc`, while marble ships `_ukee`, and video playback fell back to the software codecs. The build resolves the effective runtime properties across the base vendor/odm and donor `system`, `system_ext`, `product` and `mi_ext`, reads the donor's original vendor/odm XML variant names and scans donor binaries for enforced `_xxx_skuN` strings, applies the same fix as `HWCodecFix-v1.7.zip` directly to the vendor image: `c2.qti` hardware decoders get `rank="1"`, `c2.android` software video decoders get `rank="512"`, and every discovered `media_codecs<variant>.xml` plus `media_codecs_performance<variant>.xml` is created with the right fs_config/SELinux labels. No Magisk module or KernelSU is needed; see **Hardware video codecs (HWCodecFix v1.7)** below.
- **GPU stability (from [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build)):** KGSL preemption is disabled in the vendor post-boot script (desktop Vulkan contexts hang in the preemption ring buffer) and the Vulkan pipeline-cache SELinux rule is added when the policy declares its types. `DISPLAY_FRAME_UNLOCK=true` additionally pins SurfaceFlinger at 120 Hz (smoother, more battery).
- **Base overlay patches (from BaSO4X/marble_rom_build):** after the base overlays are copied/merged, `MiuiFrameworkResOverlay.apk` gets `green_mountain_eyecare_version=4` (HyperOS 4 eye-care) and `AospFrameworkResOverlay.apk` points its credential provider string/arrays at `com.miui.passwords` when that package is installed. The stale `devices/marble/product/overlay/` copies are not used (see **marble-specific files**).
- **Updater removed:** the donor's updater app would offer OTAs built for another phone, and installing one on marble can brick it.
- **From [HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python):** the carrier config and SystemUI device overlays, bootanimation (bundled at `prebuilts/bootanimation/bootanimation.zip`, from the Builder release `bootanimation.1.zip`), and on an Android 15 base with a HyperOS 3 donor, marble's VoiceTrigger (the donor one crashes there). `ro.miui.density.primaryscale` is dropped and `ro.miui.cust_erofs` is set. If the overlay still points AOD at `com.miui.aod`, it is redirected to the doze service in the donor's SystemUI.
- **xiaomi.eu donors:** like toraidl, the constructor of `SystemServerImpl` in `miui-services.jar` is emptied so it only calls its parent class, and `device_info.json` comes from marble. The original constructor is printed in the build log so you can see what was removed.
- **Anti-rollback:** the zip flashes the base ROM firmware. Run `fastboot getvar anti` on the phone and compare it with the base ROM before flashing. The build checks it only when `DEVICE_ANTI` is set in the environment (it is no longer a workflow input); if it is higher than the base ROM's anti value the build fails instead of risking a brick. If the base zip does not expose its anti value (xiaomi.eu recovery zips usually don't), the build only warns, so compare the numbers manually.
- **Branding (on by default):** xiaomi.eu's Settings builds the line under the HyperOS logo in About phone as `"by " + ro.build.host`. `ROM_AUTHOR` defaults to `Yudharn` (no workflow input), so `ro.build.host` is pointed at it. On xiaomi.eu donors this only happens when the SystemServerImpl anti-port check was removed, because that check reads the same prop. Set `BRANDING_BUILD_HOST: "false"` to keep the original host, or `ROM_AUTHOR=` (empty) via the environment to turn the text branding off.
- **VINTF:** the marble vendor is FCM level 6 (Android 12), which Android 17 no longer knows about. The script copies `compatibility_matrix.6.xml` from the base system into `/system/etc/vintf/` of the port (that's the framework side, the VINTF files in `/vendor` and `/odm` are left untouched). It also checks the other direction, making sure everything the vendor's matrix asks for is provided by the framework.
- **VNDK:** the VNDK v32 APEX is copied from the base into `/system_ext/apex` (or from `prebuilts/vndk` through `VNDK_FALLBACK_DIR` when the base lacks that version), and `vendor-ndk 32` is declared in a framework manifest fragment, since newer Android donors don't ship either anymore.
- **Linker:** every library the vendor/odm binaries need is checked one by one, and the result shows up in the log.
- **64-bit-only donors:** if the donor ships no 32-bit libs (`ARCH64_FIX=auto` checks `system/lib` and the ABI list), the 64-bit port guide is applied on top of the marble 64-32 vendor: `linker`/`linker_asan` and `vold` from the base (the donor's own `vold`/`vold_prepare_subdirs` are kept when the donor is a newer Android than the base, since an older `vold` dies under the newer `vold.rc` `reboot_on_failure`), odm/vendor ABI + zygote props, media omx rc/HAL removed, mediaserver import fixed. With the default `arch64_runtime=auto` the base 32-bit `linker` + libs are also overlaid into `/system` as real files (the donor 64-bit runtime APEX itself is kept untouched); APEX lib entries that are symlinks into `/system/lib` are resolved against the base `system/lib` copy instead of overwriting it with self-referential symlinks. Donors that are still 64-32 are left alone. Untested on real hardware.
- **fstab and vbmeta:** `/data` encryption is removed (in `vendor/etc/fstab.qcom` and in the first-stage fstab inside `vendor_boot`), the partitions in `ext4_partitions` are built as writable EXT4 images (no shared blocks, free space) but mounted read-only at boot by default, and verity is disabled in `vbmeta` and `vbmeta_system`. Set `MOUNT_RW=true` to also mount them rw (banking apps refuse a rw system partition; remount manually when you need to edit).
- **Weather (always installed):** the global `com.miui.weather2` APK (`Weather_G-18.0.1.6-R.apk` from its release URL, override with `WEATHER_APK_URL`) is installed at `product/priv-app/Weather` after the CN Weather folder is debloated, so the CN app is replaced by the global one.
- **Keyboard and default apps (always installed, no workflow input/toggle):** Morphe Gboard (`com.google.android.inputmethod.latin`) is installed as a system keyboard, plus Morphe YouTube (`com.google.android.youtube`) and Morphe YouTube Music (`app.morphe.android.apps.youtube.music`). They come from the `yudharn/YouTube-Patched` release links hardcoded in `scripts/port.sh` and `scripts/port_apps.sh`; the URLs are checked in stage 0, native libs are extracted next to the APK, and duplicate folders with the same package are removed. With no other keyboard left, Gboard becomes the default on its own. The Chinese keyboards (Sogou, Baidu, iFlytek) are still removed.
- **MIUISystemUIPlugin (always installed, no workflow input/toggle):** the donor `miui.systemui.plugin` is replaced by the supplied APK matching the donor HyperOS generation: `HyperOS3-MIUISystemUIPlugin.apk` for HyperOS 3 (`OS3…`) and `HyperOS4-MIUISystemUIPlugin.apk` for HyperOS 4 (`OS4…`). The choice is read only from donor props (`ro.mi.os.version.incremental`, `ro.mi.os.version.name`, `ro.miui.ui.version.name`), with `ro.build.version.sdk` as fallback (37+ = HyperOS 4, older = HyperOS 3); if neither is readable the build fails instead of installing the wrong plugin. Both APKs live under `prebuilts/MIUISystemUIPlugin/`, are copied byte-for-byte with their signatures untouched, and are installed after debloat and `devices/` independently of `APPS_FROM_URL`. If the donor already ships the package, its folder is replaced whole and native libs are extracted; if not, `product/app/MIUISystemUIPlugin` is created. Not tested on a device yet.
- **Framework signature bypass (build-time):** the build-time smali patch recipes from
  `v4.2ApkProtectionRemove@kashis_cringey_stuffs` are applied to the ported ROM's jars by
  `scripts/framework_sigpatch.py`. Android 15+ donors patch `framework.jar`
  (`ApkSignatureVerifier`); Android 13-14 donors patch `services.jar` (`ParsingPackageUtils`,
  `ScanPackageUtils`, `PackageManagerServiceUtils`); `miui-services.jar` checks are also emptied.
  No APK or helper class is installed into the ROM; the
  framework jars are modified directly, so APK signature verification is bypassed for updated or
  sideloaded system apps. Fails loudly if the toolchain (java + baksmali/smali 3.0.5) is missing
  or a target class/method is not found. Controlled by `FRAMEWORK_SIGPATCH=auto|true|false`
  (default `auto`, skipped with a warning when java/smali are unavailable).
- **PowerKeeper FPS limits (build-time):** the PowerKeeper part of Kashi's FPS Limitations Patcher v4.0 (@kashis_cringey_stuffs, public domain) is applied by `scripts/powerkeeper_fps_fix.py`: the APK dex is baksmali'd, the refresh-rate cap methods (`DisplayFrameSetting.setScreenEffect*`), the video dynamic-refresh handler, the thermal display cap and the exported cloud-test handler are remade by exact method signature, the battery-saver CPU cap path is redirected, and the dex is rebuilt and re-signed with the build test key. `POWERKEEPER_FPS_FIX` = `auto` (default) / `true` (fail if it cannot patch) / `false`. Joyose is not patched (it is debloated). Re-signing relies on the framework signature bypass above, which is on by default.
- **UI extras (build-time):** `Radius.apk` (static RRO targeting `android`, 25dp rounded popup corners) and the `framework-res` MIUI theme file that removes the navigation bar space are overlaid from `devices/marble/product/`.
- **Adreno GPU driver (build-time):** the bundled Adreno driver set (from [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build) kernel-6.6, with OpenCL/dmabufheap libraries, Vulkan/dEQP tuning XMLs and firmware for a660/a730/a740v3/gen71100) is overlaid onto the marble vendor tree by `gpu_driver_fix()` (`devices/marble/gpu_driver/vendor/lib`, `lib64`, `firmware`, `etc/permissions`). `scripts/gpu_driver_fix.py` follows BaSO4X/marble_rom_build: it appends `fs_config`/`file_contexts` entries for every shipped driver file (libraries `same_process_hal_file` 0755, firmware `system_file` 0644, permission XMLs `vendor_configs_file` 0644) plus the runtime `vendor_file_contexts` patterns, and never changes entries the base already has. `GPU_DRIVER` (workflow input `gpu_driver`, default true) gates it: with false nothing is copied or labeled.
- **BaSO4X/marble_rom_build parity (build-time, always on):** `marble_parity_fix()` (`scripts/marble_parity_fix.py`) keeps **MGLRU** by removing the SmartCache property write that disables `/sys/kernel/mm/lru_gen/enabled` from the ported system `init.rc`, removes the redundant **`swapon_all /vendor/etc/fstab.default`** from the `per_boot_created` block of `perfservice.rc`, and adds the **TurboSched** property read rules (`vendor_turbosched_prop`) for the app/media domains that the local policy declares. Undeclared domains are skipped with a warning so `secilc` cannot fail, duplicate rules are avoided, and stale precompiled policies are dropped whenever rules change. The helper then refreshes `system_ext_sepolicy_and_mapping.sha256` from the patched `system_ext_sepolicy.cil` + the matching `mapping/*.cil` (detected from `plat_sepolicy_vers.txt`, then `202604.cil`, then the only mapping file). `millet_fix()` sets **`ro.millet.netlink`** to the marble base value and falls back to **31** (like BaSO4X) when the base product/vendor/odm props do not define it. The vendor **`libvideoservice*.so`** libraries from BaSO4X are bundled under `devices/marble/vendor/lib64/` and labelled `same_process_hal_file` (0755) in `vendor_fs_config`, `vendor_file_contexts` and the runtime `vendor_file_contexts` by `vendor_lib_fix()` (`scripts/vendor_lib_fix.py`); existing stock entries are preserved.
- **Default system APKs (always installed, no workflow input/toggle):** the following APKs are bundled
  byte-for-byte under `prebuilts/default_apps/` and installed into the ported ROM after debloat/`devices/`,
  independently of `APPS_FROM_URL`. The launcher is chosen by the donor HyperOS major version (same
  detection as MIUISystemUIPlugin): HyperOS 3 gets the non-Rust HyperOS Launcher (`MiuiHome` + `XiaomiEUExt`
  + `KashiMiuiHomeOverlay` fallback), HyperOS 4 gets the Rust/Flutter launcher (`MiuiHome` + `HyperLauncherExt`
  + `KashiMiuiHomeOverlay` fallback). All come from `@kashis_cringey_stuffs` modules:
    - **Launcher:** `com.miui.home` → `product/priv-app/MiuiHome` (with `eu.xiaomi.ext` → `product/priv-app/XiaomiEuExt`
      on HyperOS 3, or `com.miui.home.kashi.ext` → `product/priv-app/HyperLauncherExt` on HyperOS 4)
    - **Security Center:** `com.miui.securitycenter` → `product/priv-app/MIUISecurityCenter` (native libs + privapp allowlist)
    - **Theme Manager:** `com.android.thememanager` → `product/app/MIUIThemeManager` (native libs)
    - **Package Installer:** `com.rosan.installer.x.revived` (InstallerX Revived, latest release) →
      `product/priv-app/InstallerXRevived` and `com.google.android.packageinstaller` →
      `product/priv-app/GooglePackageInstaller` (privileged allowlists generated from each APK)
    - **AppVault:** `com.miui.personalassistant` → `product/priv-app/MIUIPersonalAssistantPhoneOS2NoBeta`
      (native libs + privapp allowlist)
    - **Screenshot (Kashi):** `com.miui.screenshot` → `product/app/MIUIScreenshot` (native libs; extracted
      from the HyperOS Screenshot Mod v1.1 module zip)
  Duplicate copies of the same package are dropped, native libs are extracted next to each APK, and for
  privileged apps a privapp-permissions allowlist is generated (plus the supplied XMLs are copied in).
  Not tested on a device yet.
- **Google apps from the base:** if the donor has no Play Services, GSF or Play Store (typical for China ROMs), they are copied from the base ROM's product partition (`GMS_FROM_BASE=auto`, `GMS_SCOPE=core`). If the donor already has them, nothing is copied. A GMS Core shipped in the donor's `com.google.android.gmssystem` APEX (Android 17 global ROMs, e.g. `product/apex/com.google.android.gmssystem.prodvic.apex`) counts as installed, so the older base GMS is not copied over it (and does not shadow the APEX package as a duplicate).
- **Chrome when the donor has no browser:** the debloat list removes Xiaomi's browser, so if nothing browser-like is left, Chrome is installed (`BROWSER_FALLBACK=auto`). It comes from `CHROME_APK` (a link to the APK, or to an `.apkm`/`.apks`/`.xapk` bundle, installed with all its splits), or from the base ROM when that is empty. Chrome only works with a Trichrome library of exactly the same version as the one in the donor, so the build compares them first. On a mismatch Chrome is skipped and the log prints the version the donor provides, so you can pick a matching Chrome.
- **Broken Google static overlays:** `GoogleExtServicesConfigOverlay.apk` and `ModuleMetadataGoogleOverlay.apk` are dropped when the GMS package they point at (`com.google.android.ext.services`, `com.google.android.modulemetadata`) is not installed in the ROM. The donor's sminus packages do not satisfy them, and the stale overlay kills system_server before zygote (see **Google static overlays** below).
- **Static overlay signatures:** Android 16/17 PackageManager rejects static RROs that are unsigned or carry only a v1 signature (`No APK Signature Scheme v2 signature`). The base A15 marble overlays (e.g. `MiuiFrameworkResOverlay.apk`) and some donor overlays (e.g. `mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk`) are v1-only or unsigned. Preinstalled overlays on `product`/`mi_ext` accept the port test key even though it differs from the target certificate (the certificate check applies only to non-preloaded overlays), so the build re-signs every static overlay in `product/overlay` and `mi_ext/product/overlay` that lacks an APK Signing Block (v2/v3); overlays that are already signed are left untouched. `apksigner`'s v4 `.idsig` sidecars are removed and must not be shipped: with an `.idsig` next to a system overlay, PackageManager tries APK Signature Scheme v4, fs-verity measurement fails on the image (`EACCES`), and the overlay is dropped from the scan.
- **MIUI framework overlay / idmap policy:** `MiuiFrameworkResOverlay.apk` keeps the donor Android 17 APK as the shell (manifest/resource table compatible with the donor `framework-ext-res.apk`), but every value from the marble base overlay is merged into it by `type/name` (all base values are preserved; base-only resources are appended, donor-only ones kept). The build also patches `libmiui_runtime.so` (`signature` -> `public` idmap policy) and force re-signs the MIUI overlays from its hardcoded idmap list with the port test key. Without this, zygote creates their idmaps with policy `0x19` (`public|product|signature`), OMS rewrites them with `0x09` because the test key differs from the Xiaomi framework key, and Android 17 `ResourcesManager` skips WebView shared-library assets (`Skip appending shared library asset paths...`), making GMS/WebView fail with `Package not found: com.google.android.webview`. `framework-ext-res.apk` itself is not re-signed.
- **SetupWizard PAI/VPA (Play Auto Install):** `setupwizard.feature.show_pai_screen_in_main_flow=0` only hides the "More apps" wizard screen. Play Store still installs its required preload apps (e.g. Files, Google Pay, Find My Device) because GoogleRestore's `finish_restore` step and SetupWizard's `final_hold` step bind `PlaySetupServiceV2.runFinalHold`, which starts `VpaService` with the server's preload list; the local `android.autoinstalls.config.*` stub is replaced by a downloaded config APK. The real wizard flow scripts are not in `com.google.android.setupwizard` but in `com.android.provision` (`Provision.apk`, `res/raw/wizard_script_*.xml`, loaded as `android.resource://com.android.provision/raw/...`), so the build generates a static RRO `product/overlay/ProvisionPaiFix.apk` (package `com.magicporter.paifix`, target `com.android.provision`, targetSdk 37) that drops `wizard:uri` from the `finish_restore`, `final_hold`, `usb_migration_final_hold` and `final_hold_before_work_setup` actions; those steps become no-ops, `runFinalHold` is never called and nothing is auto-installed. The build also drops every `android.autoinstalls.config.*` package folder and any `PlayAutoInstallStubApp` stub from the port. GoogleRestore stays installed, and SetupWizard/Play Store APKs are not modified. A deferred PAI notification after setup (a separate Play Store hygiene job that only offers the apps) is not triggered by these scripts.
- **Gallery, Editor and Camera from URL:** the camera is replaced by default (`camera_apk_url`) and HyperOS 4 donors get the project's modded global Gallery by default (`Gallery-5.4.2.10-0907-global-TECHMUKUL.apk`, `GALLERY_OS4_APK`); HyperOS 3 and older donors keep the donor Gallery. `gallery_apk_url` still overrides the Gallery for any donor, and `MEDIAEDITOR_APK_URL` is empty (the editor URL lives in workflow `env:` because the dispatch form is capped at 25 inputs), so the Editor (removed by debloat) is not reinstalled. Fill those settings to replace the apps too (`APPS_FROM_URL`). The app folder is found by package name and replaced completely, the native libs are extracted next to the APK, and for privileged apps a permission allowlist is generated from the APK, so a newer version can't crash system_server on boot. This runs after debloat and after the `devices/` files, so it wins over both (and over the camera taken from marble). If the package inside the APK isn't the expected one, the donor app is left alone; the HyperOS 4 default Gallery fails the build instead of silently keeping the donor Gallery.
- **device_features unlock:** a few extra features are switched on in `marble.xml` and `marblein.xml` (smart FPS at the highest refresh rate, default eye-care mode, AOD fullscreen/always-on). The `unlock_features` input was removed from the workflow; set `UNLOCK_FEATURES` in the environment when running the script directly to change the list, or `none` to turn it off (empty = the defaults).
- **Debloat:** unneeded apps are removed based on `debloat_packages.txt` (see **After installing, keep in mind**).
- **boot.img and Linux 6.6:** when `prebuilts/kernel66` is present (as on this branch), the build uses the matching Linux **6.6.165** `boot.img`, `vendor_boot.img`, `dtbo.img`, `vendor` and `vendor_dlkm` modules from there, following [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build) (`kernel-6.6`). `kernel66_fix.py` deletes the stock 5.10 modules listed in `delete-manifest.txt`, overlays the 6.6 `vendor`/`vendor_dlkm` trees, and merges their `fs_config`/`file_contexts` entries (all 6.6 `vendor_dlkm` modules are labelled `vendor_file`, including `qca_cld3_qca6490.ko`, plus the bundled GPU driver labels). `KERNEL66=auto` (default) enables it when `boot.zip` exists and no custom `BOOT_IMG` is set; `KERNEL66=false` turns it off. `boot_img` still defaults to `false`; set `boot_img` to `true` to use the Melt-Rebase kernel **5.10.276** rebuilt by Yudharn (`https://github.com/yudharn/Builder/releases/download/5.10.270-Melt-Rebase-20260915_2014/boot.img`), which backports `epoll_pwait2` (needed by Android 17 donors). `boot_img=true` disables `KERNEL66=auto` and keeps the base 5.10 modules, because the 6.6 modules do not load on 5.10; combining `KERNEL66=true` with `BOOT_IMG`/`boot_img=true` is rejected for the same reason. `BOOT_IMG` also accepts a URL/path to any other boot.img. The build checks that a custom boot.img still has a ramdisk (marble has no init_boot, so first-stage init lives there) and that the kernel is the same series as the base, so if only the sublevel differs (for example 5.10.236 vs 5.10.270) it just prints a warning. If the screen or touch is dead after boot, look for `disagrees about version` or `version magic` in `dmesg`.

### Requested features and current status

This table maps the requested HyperOS 4 marble feature list to what the build actually does.
"Not bundled" or "not implemented" means the matching module/APK/patch was not present in the
supplied uploads, donor ROM or partial reference filesystem and is not silently claimed as shipped.

| Requested item | Status in this build |
|---|---|
| Fully decrypted & R/W enabled | **Implemented:** encryption/verity are disabled in fstab/vbmeta, and `rw_mount` (default `true`) builds the EXT4 partitions writable with free space. They still boot mounted read-only by default; `MOUNT_RW=true` mounts them rw at boot (banking apps refuse a rw system partition). |
| Debloated useless China apps | **Implemented:** the default `debloat_packages.txt` removes the China/telemetry apps; requested features below have explicit keep entries. |
| Restored Accessibility functionality | **Partial:** Switch Access (`com.google.android.accessibility.switchaccess` / `SwitchAccess`), `MIUIAccessibility` and `com.miui.accessibility` are protected/kept. TalkBack (`com.google.android.marvin.talkback`) is debloated by explicit request. |
| Added Corepatch & Disabled Flag Secure | **Partial:** the Corepatch equivalent is the build-time `v4.2ApkProtectionRemove` framework signature bypass (below). `Disabled Flag Secure` is **not bundled**; no smali/binary artifact exists in the available uploads, so apps that set `FLAG_SECURE` still block screenshots. |
| Added Revived Installer (XAPK support) | **Implemented:** the latest InstallerX Revived release (`com.rosan.installer.x.revived`) is installed as a privileged app in `product/priv-app/InstallerXRevived` with a generated privapp allowlist, next to Google's package installer. XAPK/APKS bundles can be opened with it; the donor's stock MIUI installer stays installed as the system fallback. Build-time URL app slots can unpack `.apkm`/`.apks`/`.xapk` bundles with `scripts/apk_bundle.py`, but that is not an on-device XAPK-capable installer UI. |
| Added Joyose Peace | `Joyose Peace` is **not bundled/applied**: no patch artifact exists. `com.xiaomi.joyose` is debloated by explicit request. |
| Added Google Play Store | **Implemented when the donor lacks it:** `GMS_FROM_BASE=auto` copies Play Services, GSF and Play Store (`com.android.vending`) from the base ROM, and `com.android.vending` is protected from debloat. |
| Added Gallery + Global Calendar | **Implemented:** donor Gallery (`com.miui.gallery` / `HyperGalleryPluginCn`) and Global Calendar (`com.xiaomi.calendar` / `MiuiCalendarGlobal`) are kept/protected; HyperOS 4 donors get the project's modded global Gallery by default, and `gallery_apk_url` can still override it. |
| Fixed delayed notifications (even after clearing recents) | **Not implemented:** no notification-delay prop, smali or overlay fix was found in this repo, the donor, or the partial reference; not claimed as fixed. |
| Fixed Quick Share & Mi Share | **Partial:** GMS/Quick Share comes from the base when missing; Mi Share (`com.miui.mishare.connectivity` / `MiShare`) is debloated by explicit request and no separate Quick Share/Mi Share patch is bundled. |
| Fixed haptics with media playback | **Partial:** the included vendor AIDL vibrator bridge fixes the `IVibrator/default` HAL path; the optional `EXTRA_PROPS=true` haptics props exist but are off by default. Media-playback haptics specifically is not device-tested and no separate media-haptic patch is bundled. |
| Fixed IR Remote | **Partial:** the IR app (`com.duokan.phone.remotecontroller`) is kept when the donor ships it, but the marble base vendor exposes only HIDL IR while Android 16+ waits for AIDL, and no IR bridge/policy is bundled (see **IR blaster and vibration**); `hasIrEmitter()` stays false. |
| Fixed Theme reset issue | **Partial:** the bundled Kashi Theme Manager is always installed over the donor app; no separate theme-reset patch is bundled and that bug was not device-tested. |
| Fixed fingerprint delay | **Not implemented:** marble biometric/fingerprint overlays are taken from the base, but no fingerprint-delay prop or tweak exists in the available files; not claimed as fixed. |
| Screenshot (Kashi) | **Implemented:** the Kashi HyperOS Screenshot mod v1.1 (`com.miui.screenshot`, from the `HyperOS_ScreenshotV1.1@kashis_cringey_stuffs` module) is bundled as a valid APK under `prebuilts/default_apps/screenshot/MIUIScreenshot.apk` and always installed over the donor screenshot app with its native libs; the earlier corrupt copies are no longer used. |
| Stock App Vault (patched) | **Implemented:** the bundled Kashi AppVault (`com.miui.personalassistant`) is always installed to `product/priv-app/MIUIPersonalAssistantPhoneOS2NoBeta` with its privapp allowlist; the old donor `PersonalAssistant` folder is removed first. |
| Added VoLTE status bar icon | **Not implemented:** no VoLTE icon prop/overlay patch is bundled; carrier/IMS behavior comes from the donor and base telephony config. |
| Added Extra Dim & corner radius overlay | **Partial:** marble's existing display/framework overlays are copied from the base (brightness, cutout, rounded corners), but no additional Extra Dim or corner-radius overlay is bundled. Separately, the 1000NitsUnlock v0.2 marble panel XML patch is included in the vendor image (see **1000NitsUnlock** above), which is a brightness-limit unlock, not an Extra Dim overlay. |
| Enhanced Keyboard + Gboard (with iOS emojis) | **Partial:** Morphe Gboard is installed as the system keyboard by default (and becomes the default IME once Chinese keyboards are debloated). The Kashi Enhanced Keyboard module and iOS emoji resources are **not bundled**. |

## What's inside the zip

```
META-INF/                 installer: baso4x (default BaSO4X-style shell installer, English messages, Yudharn branding), base (from xiaomi.eu) or ours (legacy generated)
images/abl.img ... xbl_ramdump.img   marble firmware
images/boot.img           kernel (prebuilts/kernel66 Linux 6.6.165 by default when present; Melt-Rebase 5.10.276 if boot_img is true; stock marble otherwise)
images/vendor_boot.img    kernel66 vendor_boot.img if enabled, then patched (fstab)
images/dtbo.img           kernel66 dtbo.img if enabled, otherwise from the base
images/vbmeta.img, vbmeta_system.img
images/cust.img
images/super.img          raw super partition (base; ours/baso4x when RECOVERY_SUPER=raw)
super.img.zst             compressed super partition at zip root (baso4x with RECOVERY_SUPER=zst)
bin/zstd                  arm64 zstd helper used by baso4x with RECOVERY_SUPER=zst
```

A few things are done this way on purpose:

- **recovery.img is not included**, so the OrangeFox on your phone stays untouched.
- **super is one file.** The xiaomi.eu installer normally writes super from 9 sparse chunks; here it is a single raw `images/super.img` streamed straight to the partition. The default `baso4x` installer with `RECOVERY_SUPER=zst` keeps it compressed as a single root `super.img.zst` and unpacks it with the bundled `bin/zstd`; set `RECOVERY_SUPER=raw` for `images/super.img`. `SUPER_SINGLE: "false"` brings back the sparse chunks for `base`.
- **The generated installer flashes and clears app/dalvik cache only.** `baso4x` and `ours` remove `/data/cache`, `/data/dalvik-cache` and `/data/system/package_cache` after flashing, matching BaSO4X. Any other bootloader lock/unlock command, format command or data/internal-storage/cache wipe command in META-INF is neutralized during the build (only that exact safe cache cleanup line is allowlisted), and if one somehow slips through the build fails on purpose. The base/ours generated `super` write is wrapped in `ifelse(..., abort(...))`, so a damaged zip stops the install with a clear error instead of reporting success after writing `super` only partially.

## Building

1. Fork or clone this repo.
2. Open the **Actions** tab, pick **Port HyperOS -> marble (Recovery)**, and click **Run workflow**.
3. Fill in the inputs:

| Input | What to put there |
|---|---|
| `base_rom_url` | link to the xiaomi.eu marble zip (sourceforge). It has to be the recovery zip, since its META-INF is reused as the installer |
| `port_rom_url` | link to the donor's full OTA zip (the one with `payload.bin` inside) |
| `ext4_partitions` | default `system system_ext mi_ext vendor odm vendor_dlkm`: these partitions are EXT4 and can be edited directly on the phone. Anything not listed becomes EROFS (read-only). `vendor_dlkm` is rebuilt from the base as EXT4 too. `product` is left out because as EXT4 it alone is ~4.9 GB and super does not fit; add it if you really need product rw, but then you must debloat or drop another partition. If a donor does not fit, the build fails with a message instead of silently switching to EROFS (see *When the super partition is full* below) |
| `installer` | `baso4x` (default) builds the BaSO4X-style shell installer with English messages and Yudharn branding: `bin/zstd` + root `super.img.zst` when `RECOVERY_SUPER=zst` (or `images/super.img` when `raw`), flashing every A/B image found plus non-AB `cust`/`rescue`/`persist`; it works with any base ROM. `base` reuses the META-INF from the base ROM, so the base must be a recovery zip (xiaomi.eu). `ours` keeps the legacy generated installer (`META-INF/zstd` + `images/super.img*`) and also works with a fastboot ROM or an OTA zip base. All options are flash-only; `baso4x` and `ours` clear the standard app/dalvik cache directories after flashing. The build neutralizes bootloader lock/unlock and any other data/internal-storage/cache wipe commands |
| `arch64_runtime` | `auto` (default) auto-detects a 64-bit-only donor (abilist without `armeabi-v7a` and/or empty `system/lib`) and, when detected, directly runs the whole 64-bit process including the experimental 32-bit runtime overlay: keep the donor 64-bit runtime but overlay the base 32-bit linker + libs into `/system` so the base 32-bit vendor HALs can run. `off` keeps the donor runtime untouched (32-bit runtime warnings are expected). `base32` forces the overlay on. Not tested on a device yet |
| `shared_lib_fix` | Android 17's strict `multiArch` ABI check rejects a donor APK that declares `multiArch=true` but only ships 64-bit native libs on the 64-32 marble target. Such an APK (e.g. `com.xiaomi.continuity.sdkapp`) is not scanned, so packages that require its shared library lose all their libraries (`com.android.phone` then crashes on `ExtTelephonyManager`). `auto` (default) adds a legacy `<library>` mapping for API 37+ donors, `true` always, `false` off |
| `iorapd` | `persist.sys.stability.PrereadEnable` in the donor product props. `auto` (default) forces it to `false` for Android 17 donors because `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide (otherwise it crash-loops every ~5 s). `keep` keeps the donor value, `off` forces `false` for any donor |
| `material_props` | HyperOS 4 **Advanced textures** / **Visual style** props (`persist.sys.background_blur_*`, `bionic_material`). `auto` (default) sets them for Android 16+ donors when the base vendor supports background blur, `true` always, `false` off |
| `extra_props` | optional extra props from issue #9 (safe subset of the reference CraftyOS RC1.0 list and reviewed safe props from `Prop.txt`): `off` keeps them out, `true` applies the safe subset (scheduler/minfree, perf HAL/input boost, audio HIFI/offload/capabilities, media feature flags, Bluetooth A2DP/codec/profile capabilities, lightweight UX/clipboard/IME/touch props, haptics) and enables the runtime tweaks (thermal profile, I/O scheduler, package disable); `all` additionally applies every remaining `Prop.txt` prop except logging/telemetry (255 total; experimental; the workflow form defaults to `all`, `port.sh` itself to `off`). Props marked not recommended or risky (debug.* except the two requested SkiaGL render props, the requested render/sf props, logging/telemetry, thermal limit, density, display/HDR/blur/GPU/UI tuning, security/privapp, absolute-volume overrides, empty Gboard themes) are never added |
| `gpu_driver` | `true` (default) applies the bundled Adreno GPU driver (from BaSO4X/marble_rom_build kernel-6.6) over the marble vendor tree; `false` keeps the base driver |
| `boot_img` | `true` = use the Melt-Rebase boot.img from its release URL (kernel 5.10.276, rebuilt by Yudharn, `epoll_pwait2` backported) and keep the base 5.10 modules (`KERNEL66=auto` turns off). `false` (default) = use the bundled Linux 6.6 kernel from `prebuilts/kernel66` when present, otherwise the stock marble kernel from the base ROM. `BOOT_IMG` can still be set to another boot.img URL/path via the environment |
| `camera_apk_url` | `MiuiCamera` APK to install. The default replaces the donor camera with a working one. Empty = keep the camera from the base/donor |
| `gallery_apk_url` | `MiuiGallery` APK to install. Empty = HyperOS 4 donors use the project's default Gallery (`GALLERY_OS4_APK`), older donors keep the donor Gallery |
| `rom_version` | optional suffix for the output zip/artifact name and the About phone OS version line: empty = no suffix, `v1` = `HyperYDOS-v1_..._port_<date>.zip` and `4.0.100.1 (v1)` on About phone |
| `fit_fallback_erofs` | `false` = when super does not fit the build fails with a clear message. `true` = rebuild the biggest EXT4 partitions as EROFS automatically (the workflow form defaults to `true`) |
| `debloat` | extra paths to remove, space separated. Can be left empty |
| `disable_encryption` | leave it `true` |
| `rw_mount` | `true` by default: the EXT4 partitions are built writable (free space, no shared blocks) so you can remount and edit them. They still boot read-only - set `MOUNT_RW=true` (environment) if you want them mounted rw from boot, but banking apps refuse a rw system partition |
| `debug_adb` | `false` by default (release build). `true` enables adb from boot (`ro.adb.secure=0`, debuggable) for logcat during a bootloop; a debuggable build cannot pass Play Protect certification, so turn it on only when debugging. |
| `recovery_img_url` | leave it empty |
| `release_repo` | empty = output goes to Artifacts. Set it to `owner/repo` to upload to a Release instead (needs the `RELEASE_TOKEN` secret) |

4. Wait for it to finish, then grab the zip from the **Artifacts** section of the run page. The zip is kept for 90 days. If the build fails, the working logs are uploaded as a separate artifact for 7 days.

`super_size` is fixed to `9663676416` in the workflow `env:` (`SUPER_SIZE`, marble's super partition size) and `MEDIAEDITOR_APK_URL` is an `env:` setting (empty by default), so the dispatch form stays within GitHub's 25-input cap.

Always installed with **no workflow input/option**: Morphe Gboard (system keyboard), Morphe YouTube, Morphe YouTube Music, the donor-matching MIUISystemUIPlugin APK (HyperOS 3 or HyperOS 4), the default system APKs (HyperOS 3/4 launcher, Security Center, Theme Manager, Package Installer, AppVault), the build-time framework signature bypass, and the HyperYDOS About phone branding (below).

If the build fails, open the **Port ROM** step in the log. Every stage has a header (0/7 through 7/7), and the `[warn]` or `[fail]` lines usually point right at the problem.

### When the super partition is full

If stage 6/7 stops with *partitions exceed super capacity*, the log says how many MB are missing. In stage 6 the `LEFT` line also shows how much room is left on a successful build. To make it fit:

1. Debloat more. The log lists the 25 largest apps of the donor (stage 4), and you can add them to `debloat_packages.txt` or to the `debloat` input.
2. Lower `EXT4_HEADROOM_MB` or `EXT4_MARGIN_PCT` (see below). Every EXT4 partition carries its own free space, so this adds up over the partitions in the list.
3. Remove a partition from `ext4_partitions`. `product` is by far the biggest saving, since EXT4 is much larger than EROFS for it; that is why it is not in the default list.

### Settings you can change in the workflow

These live in the `env:` block of `.github/workflows/port-hyperos.yml` (the defaults in the scripts are the same unless noted).

| Setting | Default | What it does |
|---|---|---|
| `EXT4_HEADROOM_MB` | `32` | free space added to every EXT4 partition built writable (`rw_mount`). Small on purpose so the EXT4 partitions fit in super |
| `EXT4_MARGIN_PCT` | `104` | EXT4 image size as a percent of its content. If it is too tight the build retries by itself |
| `EXT4_RETRY_PCT` | `105` | how much bigger each retry makes the image (percent) |
| `MOUNT_RW` | `false` | mount the EXT4 partitions rw at boot. Off by default: a rw system partition is detected by banking apps (DANA etc.) and they refuse to run. The images stay writable either way, so `mount -o remount,rw /system` works when you need it. Env only |
| `GMS_FROM_BASE` | `auto` | `auto` copies Play Services / GSF / Play Store from the base only if the donor lacks them, `true` always fills in what is missing, `false` turns it off |
| `GMS_SCOPE` | `core` | `core` is GMS, GSF, Play Store and what they need. `all` copies every `com.google.android.*` app of the base (WebView, Chrome and keyboards excluded) |
| `BROWSER_FALLBACK` | `auto` | `auto` installs Chrome only if the donor has no browser after debloat, `true` always, `false` never |
| `CHROME_APK` | link to `com.android.chrome.apkm` | where Chrome comes from. Empty = try the base ROM. Needs a Trichrome version that matches the donor |
| `CHROME_FROM_BASE` | `true` | when `CHROME_APK` is empty, copy Chrome from the base ROM if it has one |
| `APPS_FROM_URL` | `true` | install default YouTube/YouTube Music and replace Gallery, Editor and Camera with the URLs from the inputs above. `false` turns these URL installs off (Gboard, MIUISystemUIPlugin and the default system APKs are separate and always installed) |
| `BOOT_IMG` | empty | extra boot.img URL/path (environment only; `true`/`bundled` = the Melt-Rebase kernel above, `false`/empty = none). Cannot be combined with `KERNEL66=true` |
| `KERNEL66` | `auto` | `auto` applies the bundled Linux 6.6 kernel from `prebuilts/kernel66` when `boot.zip` exists and no `BOOT_IMG` is set; `false` disables the kernel66 overlay and `true` requires its assets. Env only (the workflow sets `auto`) |
| `PORT_PARTITIONS` | `system system_ext product mi_ext` | partitions taken from the donor. Keep `mi_ext`: when it is missing from the list the base `mi_ext` is kept as-is, and on a cross-version port it shadows the ported product at runtime (stale priv-apps, 0-byte stubs, overlayfs mounts). The build warns when `mi_ext` is not in the list. When `HW_CODEC_FIX` is enabled, the donor `vendor`/`odm` images are also unpacked temporarily for the codec variant scan and removed after it (they are still not ported unless listed here) |
| `ARCH64_FIX` | `auto` | `auto` applies the 64-bit guide only when the donor is detected 64-bit-only (no `armeabi-v7a` in the abilist and/or empty `system/lib`). `true` forces it, `false` turns it off |
| `ARCH64_COPY_LIB` | `auto` | `auto` copies the base `system/lib` + `system_ext/lib` 32-bit libs only where the donor has none. `true` overwrites everything, `false` copies nothing |
| `ARCH64_RUNTIME` | `auto` | inside the 64-bit flow: `auto` overlays the base 32-bit `linker` + libs into `/system` when a 64-bit-only donor is detected (experimental), `base32` forces the overlay, `off` keeps the donor runtime untouched. The workflow input `arch64_runtime` sets this |
| `SHARED_LIB_FIX` | `auto` | `auto` adds a legacy shared-library mapping in `system_ext/etc/permissions` for Android 17 donors when a `multiArch` APK has only 64-bit libs, `true` always, `false` off. The workflow input `shared_lib_fix` sets this |
| `HW_CODEC_FIX` | `true` | applies the HWCodecFix v1.7 build-time patch to the base vendor codec XMLs: ranks the `c2.qti` hardware decoders first, the software video decoders last, and creates every codec/performance XML variant discovered from the ported ROM's effective runtime properties, its donor vendor/odm XML names and donor binary strings (any donor suffix, not just `_canoe_sku3`). On an Android 17 donor the build fails when no donor-specific variant could be found instead of packing a ROM that may still fall back to software codecs. `false` skips it. Environment only (always on by default, no workflow input) |
| `HW_CODEC_STOCK_VARIANT` | empty | stock codec XML suffix new variants are copied from (`--stock-variant`). Empty = auto; marble defaults to `_ukee`, the device's runtime variant. Set it when a base vendor ships several SoC variants and the auto choice would copy the wrong one. Environment only |
| `DISPLAY_FRAME_UNLOCK` | `false` | `true` writes the SurfaceFlinger frame-limit props (idle/touch/display timers pinned, content detection off, 120 Hz display props) into `product/etc/build.prop`. Smoother, but keeps the GPU busy and uses more battery. Environment only |
| `VNDK_FALLBACK_DIR` | `prebuilts/vndk` | where `vndk_compat` looks for a `com.android.vndk.vNN.apex` when the base ROM does not ship the version the vendor links against. The base ROM is always preferred |
| `BOOT_ANIM` | `prebuilts/bootanimation/bootanimation.zip` | where `files_from_base` takes the bootanimation.zip to copy into `product/media` (path or URL; empty = the repo copy). The base ROM copy is the fallback |
| `NATIVE_MARBLE_TOOLS` | `auto` | runs the native marble tools from `tools/` when the toolchain is available: the Bluetooth Audio AIDL bridge (needs NDK r27d, Rust with the `aarch64-linux-android` target, and 7z) and the Dolby AC-4 OMX compatibility layer (needs NDK r27d). The port workflow installs all of it. `true` fails when the toolchain is missing, `false` skips both. Environment only |
| `IORAPD` | `auto` | `persist.sys.stability.PrereadEnable`: `auto` sets it to `false` for Android 17 (API 37) donors so `iorapd` does not crash-loop, `off` sets `false` for every donor, `keep` leaves the donor value. The workflow input `iorapd` sets this |
| `MATERIAL_PROPS` | `auto` | writes the HyperOS 4 material props (`persist.sys.background_blur_*`, `persist.sys.advanced_visual_release`, `persist.sys.bionic_material_supported`) into `product/etc/build.prop`: `auto` only for Android 16+ donors with a blur-capable base, `true` always, `false` off. The workflow input `material_props` sets this |
| `EXTRA_PROPS` | `off` | optional extra props from issue #9 (safe subset of the reference CraftyOS RC1.0 list plus reviewed safe props from `Prop.txt`): `off` leaves the build unchanged and keeps the device runtime tweaks inactive, `true` applies only the safe subset (scheduler/affinity/minfree, perf HAL/input boost, audio HIFI/offload/capabilities, media feature flags, Bluetooth codec/profile capabilities, lightweight UX props, haptics) plus the runtime tweaks and never the not-recommended/risky props (privapp=log, debug.* except the requested SkiaGL render props, thermal limit, density 440, hibernate, display cwb/svi, safemedia bypass, SF timers, branding). `all` additionally applies every remaining `Prop.txt` prop except logging/telemetry (268 props; experimental). The workflow input `extra_props` sets this |
| `AI_KEY_FIX` | `auto` | sets `input_shortcut_support_ai_key=false` in the donor `mi_ext` cust features so Settings hides the **AI button** row: `auto` for marble only, `true` always, `false` off. Environment only: GitHub caps the dispatch form at 25 inputs, so the form has no field for it |
| `CELLBROADCAST_FROM_BASE` | `auto` | copies `com.android.cellbroadcastreceiver` (and its privapp allowlist) from the base when the donor only ships the cell broadcast service: `auto`, `true`, `false`. Environment only, same 25-input cap |
| `FRAMEWORK_SIGPATCH` | `auto` | build-time APK signature bypass patch from `v4.2ApkProtectionRemove@kashis_cringey_stuffs`: Android 15+ patches `framework.jar` (`ApkSignatureVerifier`), Android 13-14 patches `services.jar` (`ParsingPackageUtils`, `ScanPackageUtils`, `PackageManagerServiceUtils`), and `miui-services.jar` checks are emptied. `auto` runs when java + baksmali/smali are available, `true` requires them and fails the build if missing, `false` turns it off. Environment only (no workflow input due to the 25-input cap) |
| `LUNARIS_DOLBY` | `off` | workflow `lunaris_dolby`: `true` installs Lunaris Dolby Atmos (`org.lunaris.dolby`, from the reference CraftyOS build) into `product/priv-app` with its privapp allowlist and hiddenapi whitelist. Its notification-listener binding is a signature permission, so automatic profile switching stays unavailable without the platform signature |

The camera/boot links in the defaults point to the `Yudharmdn/boot-melt-rebase` release and the Gboard/YouTube/YouTube Music links point to the `yudharn/YouTube-Patched` release. The links are checked in stage 0/7, so a dead link fails the build in seconds instead of after 20 minutes. Links must be direct HTTP(S) URLs; Google Drive or MediaFire share pages are not supported (the HTML page would be downloaded instead of the file). There is also `APPS_FORCE=true` (script only) to install an APK whose package name is not the expected one, and `CHROME_FORCE=true` to install Chrome even when the Trichrome version does not match (it will not run).

### Does it work with an Android 16 donor?

Yes. The script isn't tied to Android 17. All the checks (VINTF, VNDK, linker) adapt to whatever is in the donor ROM.

### Android 17 donors and the kernel (`epoll_pwait2`)

An Android 17 (API 37) donor's framework calls `epoll_pwait2`, which Linux only provides from 5.11 on. The marble stock kernel is 5.10.236, so RenderThread logs `Poll failed ... Function not implemented` and the boot hangs after the launcher. When `prebuilts/kernel66` is present, the default Linux 6.6.165 kernel already provides `epoll_pwait2`, so no extra change is needed. Without the bundled kernel, set `boot_img` to `true` (Melt-Rebase 5.10.276 - a local copy of this build was verified to contain `__arm64_sys_epoll_pwait2`) or point `BOOT_IMG` at a kernel that provides the syscall. Glow-Kernel v5.3 (5.10.265) is confirmed working by the issue reporter: Qualcomm's 5.10 tree backports the syscall, so a 5.10 kernel can still be enough. The version alone does not tell (5.10.236 and 5.10.265 are the same series), so the build only prints the requirement and does not block a stock kernel. With an Android 16 donor or older, the stock kernel is fine.

### Android 17 donors and `iorapd`

An Android 17 donor's `product/etc/build.prop` defaults to `persist.sys.stability.PrereadEnable=true`, which starts `iorapd`. `iorapd` needs `/dev/iorap_dev`; neither the stock 5.10.236 kernel nor Glow-Kernel 5.10.265/275 ships that driver, so `iorapd` exits with status 1 and init restarts it every ~5 seconds (88 lines in one boot, reported on-device). It does not block boot by itself, but it wastes CPU/battery and fills the log. With the default `iorapd=auto` the build sets the prop to `false` for Android 17 donors; older donors keep their donor value. Use `iorapd=keep` to leave the donor value untouched, or `off` to force `false` for any donor. No rc editing is needed.

### Android 17 and 64-bit-only `multiArch` shared libraries

Android 17 enforces `PackageAbiHelperImpl.maybeThrowExceptionForMultiArchCopy()` for `multiArch` shared-library APKs: an APK that has `multiArch=true` but only ships one ABI cannot be scanned on a device that natively supports both 64-bit and 32-bit ABIs. A donor such as `hongkong-ota_full-OS4.0.27.0.XFRCNXM` ships `product/app/LyraSdkSpp/LyraSdkSpp.apk` (`com.xiaomi.continuity.sdkapp`, shared library `continuity_sdk_app`) with only `lib/arm64-v8a`. The package fails the scan, so `com.android.phone`, which requires `continuity_sdk_app`, gets an empty shared-library classpath and crashes with `NoClassDefFoundError: Lcom/qti/extphone/ExtTelephonyManager`.

With the default `shared_lib_fix=auto`, API 37+ donors get a generated `system_ext/etc/permissions/hyperos-port-shared-libs.xml`:

```xml
<permissions>
    <library name="continuity_sdk_app" file="/product/app/LyraSdkSpp/LyraSdkSpp.apk" />
</permissions>
```

`SystemConfig` then registers the library against the APK directly (legacy shared-library path), even though the package itself is not installed; the phone process can load its classes. `true` applies the same mapping for older donors, `false` disables it. This was tested live by the issue reporter on the Dec-14 build: Phone stays up, both SIMs load and the IMEI is readable. The package is still not installed as a package, only available as a classpath library.

### Launcher/Recents with a base brand mismatch (POCO base, Xiaomi/Redmi donor)

The marble base is a POCO ROM, so `ro.product.brand=POCO` comes from the base vendor/odm SKU props. The donor's `system_ext/etc/init/init.miui.ext.rc` branches on that brand:

```
on init && property:ro.product.brand=POCO
    setprop ro.miui.product.home com.mi.android.globallauncher
```

A Xiaomi/Redmi donor ships `com.miui.home` (`product/priv-app/MiuiHome/MiuiHome.apk`) and no global launcher, so SystemUI/WMShell treat home as a third-party launcher:

```
ShellRecents: switch task by recents on 3p home
LauncherProxyService: proxy=null
Failed to find provider info for com.mi.android.globallauncher.launcher.settings
```

The Recents button/gesture then does not open the overview and the app-close animation is the simplified one.

`ro.*` properties are write-once, so the rc `setprop` cannot override a value an earlier build.prop already set (it fails with `Failed to set property`). That is why the reference CraftyOS port fixes this by adding `ro.miui.product.home=com.miui.home` to `product/etc/build.prop` and leaves the stock rc alone.

The build now picks the launcher that is actually installed (`scripts/apk_index.py` reads the APK manifests) and:

- writes `ro.miui.product.home=<installed launcher>` into `product/etc/build.prop` (falling back to `mi_ext`/`system_ext`/`system` build.prop if product is missing), the reference-port behaviour;
- keeps every other build.prop that already carries the key at the same value, so no stale `com.mi.android.globallauncher` survives in a partition that loads earlier;
- rewrites every `setprop ro.miui.product.home` line in the donor **and** base init rc files, so an image where no build.prop sets the key still ends up with the right launcher.

It works in both directions:

- POCO base + Xiaomi/Redmi donor (only `com.miui.home`) -> `com.miui.home`;
- Xiaomi/Redmi base + POCO donor (only `com.mi.android.globallauncher`) -> `com.mi.android.globallauncher`;
- both launchers installed -> the donor's own `ro.miui.product.home` when it points at an installed launcher, otherwise `com.miui.home`.

No workflow input is needed. If no known MIUI/HyperOS launcher is found, the rc is left untouched and the log says so, instead of guessing.

### HyperOS 4 material toggles (Advanced textures / Visual style)

HyperOS 4 Settings (`MiuiDisplaySettings`) only adds the **Advanced textures** checkbox when `persist.sys.background_blur_supported=true`, and the **Visual style** selector only when `persist.sys.bionic_material_supported=true`; miuix `HyperMaterialUtils` also reads `persist.sys.background_blur_status_default`, `persist.sys.background_blur_version` and `persist.sys.advanced_visual_release`. The donor ROM does not ship any of them, so Display & brightness has neither toggle.

The build writes all five into `product/etc/build.prop` (and keeps any other build.prop that already carries them in sync, because `persist.*` is write-once):

```
persist.sys.background_blur_supported=true
persist.sys.background_blur_status_default=true
persist.sys.background_blur_version=2
persist.sys.advanced_visual_release=4
persist.sys.bionic_material_supported=true
```

`material_props` (`auto` by default) only applies them for Android 16+ donors, and skips with a warning when the base vendor reports `ro.surface_flinger.supports_background_blur=0`, so the toggles never show up without a working blur. `true` forces them, `false` turns the block off. Because they are `persist.*` props, a clean `/data` is needed for the build.prop value to be used; on an existing install the value already stored in `/data/property` wins.

### AI button Settings entry

Settings lists an **AI button** row that is removed only when `SettingsFeatures.SUPPORT_AI_KEY_FUNCTION` is false. That flag comes from the donor `mi_ext` cust feature `input_shortcut_support_ai_key`, which is `true` there. marble (POCO F5) has no AI key, so the row opens a page for hardware that does not exist.

`hide_ai_key` (`AI_KEY_FIX=auto`) sets `input_shortcut_support_ai_key` to `false` in `mi_ext/product/etc/cust_features/device_features.xml` (only that file, the sibling cust XML files stay untouched). The other AI gates (`ai_settings`, `ai_button`) already come from the base `marble.xml` with `support_ai_task=false`. `true`/`false` force or disable it.

### Donor rear-screen payload

A donor with a second display ships `com.xiaomi.subscreencenter` (`product/app/subscreencenter`, wherever a donor puts it) plus `.../etc/pipeline_infos/com.xiaomi.subscreencenter`. marble has one display, so the app is only dead weight: a notification listener that receives every notification, a daily `RTC_WAKEUP` telemetry alarm and ~19 MB resident, while the app itself logs `skip bind: IS_INDEPENDENT_REAR_DEVICE=false`. The build drops both paths.

Settings that were already written by an earlier boot of that app (a pre-granted notification listener, `ime_support_subscreen=true`) live in `/data`, not in the image. On an existing install they can be cleared once with:

```
adb shell su -c 'cmd notification disallow_listener com.xiaomi.subscreencenter/com.xiaomi.subscreencenter.smartassistant.SmartAssistantNotificationListenerService'
adb shell su -c 'settings put secure ime_support_subscreen false'
```

### Cell broadcast receiver from the base

A donor that ships `com.android.cellbroadcastservice` but no `com.android.cellbroadcastreceiver` makes `MiuiPhoneUtils` log `IllegalArgumentException: Unknown component: ...CellBroadcastReceiver`, and emergency alerts cannot arrive. The receiver is a plain privileged app, so `cellbroadcast_from_base` (`CELLBROADCAST_FROM_BASE=auto`) copies it from the base ROM together with its privapp allowlist when the donor has none. `true` always copies, `false` turns it off. If the donor ships a *different* receiver package (for example `com.google.android.cellbroadcastreceiver`), `auto` does not add the AOSP one on top of it — two receivers for the same broadcasts mean duplicate alerts — and says so; `true` forces the copy anyway. The copy is the base app on top of a newer framework, so emergency-alert reception still needs a device test with a test alert.

### Hardware video codecs (HWCodecFix v1.7)

On a HyperOS 4 / Android 17 or other cross-version donor, video playback fell back to the software codecs because the ported framework requests the donor's codec XML variant(s) in `/vendor/etc`, while the marble vendor (xiaomi.eu HyperOS 3 base) ships the `_ukee` variant. The suffix is not fixed to one device and is not always visible in the properties: on HyperOS 4 the framework can log `Using enforced media codec XML variant: _canoe_sku3` while the effective `ro.media.xml_variant.codecs` still says `_ukee`. The build therefore collects variant names from four sources: the effective runtime properties (Android init load order `system -> system_ext -> vendor -> odm -> product -> mi_ext`, including `import` lines and `${ro.boot.product.hardware.sku}`), the donor's original vendor/odm XML filenames, the Android 17 `ro.video.enforce.xml_variant` property (which the framework honors before `ro.media.xml_variant.codecs`), and a scan of donor binaries for `_xxx_skuN` strings. Audio variants (`*_audio`) are ignored. The donor `vendor.img`/`odm.img` are read directly (EROFS/ext4, without unpacking the whole partition). A separate `codecs_performance` suffix is honored, and when a property is unset the framework's default unprefixed `media_codecs.xml` / `media_codecs_performance.xml` names are used. New variant files are copied from the stock variant named by `HW_CODEC_STOCK_VARIANT` (marble: `_ukee`), falling back to the variant included by `media_codecs.xml`, then the `ro.board.platform` one, then the one with the most hardware decoder entries.

`scripts/hw_codec_fix.py` (run by `port.sh` as `hw_codec_fix`, always on unless `HW_CODEC_FIX=false`) is the build-time equivalent of `HWCodecFix-v1.7.zip`, so the fix is inside the vendor image and no Magisk module/KernelSU is needed on the phone:

- `c2.qti.avc/hevc/vp9.decoder*` entries in `vendor/etc/media_codecs<variant>.xml`, `media_codecs<variant>_vendor.xml` and `media_codecs.xml` get `rank="1"` (highest priority; existing rank attributes on those lines are replaced).
- `c2.android.*.decoder` video entries in `media_codecs_google_c2_video.xml` get `rank="512"` (software last).
- `media_codecs<variant>.xml` is created from the patched stock variant XML for every discovered variant (requested + donor XML + binary strings) when the name is missing, and `media_codecs_performance<variant>.xml` is copied from the stock performance XML when missing. New files get the `fs_config` owner/mode and SELinux label of the stock file they were copied from, plus an entry in `vendor/etc/selinux/vendor_file_contexts`. If an earlier search path (`/product/etc` or `/odm/etc`) already ships a matching XML that shadows `/vendor/etc`, it is ranked as well.
- The patch is idempotent and fails the build loudly if a variant XML cannot be created, the variant property contains an unsafe filename, a patched line would have duplicate rank attributes, the stock XML has no hardware decoder entries, the MediaCodec count changes, or (on an Android 17+ donor) no donor-specific variant could be found at all. Older donors keep the stock variant and still build. `port.sh` unpacks the donor `vendor.img`/`odm.img` even when they are not in `PORT_PARTITIONS`, so this scan always sees the donor's original vendor/odm codec XML names instead of silently skipping missing images; a missing donor image now logs a warning.

Verify on the phone after flashing with `adb shell dumpsys media.player` (video/avc decoder list should show the `c2.qti` hardware decoder first) and play a YouTube video; the logcat should no longer show the software codec (`c2.android.*.decoder`) being chosen first.

### IR blaster and vibration: the hardware gaps (issue #3 / #4)

The Android 16/17 framework asks `ServiceManager` for AIDL HAL instances, while the marble base vendor (the HyperOS 3 xiaomi.eu base, whose vendor blobs report `ro.vendor.build.version.release=12`) exposes some of them as HIDL or under a Xiaomi instance name:

| Feature | Base vendor provides | Framework waits for | Result |
|---|---|---|---|
| IR blaster | HIDL `android.hardware.ir@1.0::IConsumerIr/default` | AIDL `android.hardware.ir.IConsumerIr/default` | fixed by the included `ir-bridge` |
| Vibration | AIDL `android.hardware.vibrator.IVibrator/vibratorfeature` | AIDL `android.hardware.vibrator.IVibrator/default` | fixed by the included `vibrator-bridge` |

**Vibration is fixed with a vendor AIDL bridge** shipped in `devices/marble/vendor/` (source in `scripts/vibrator_bridge.cpp`, Apache-2.0):

- `vendor/bin/hw/vibrator-bridge` registers `android.hardware.vibrator.IVibrator/default` and transparently forwards every Binder transaction (including callbacks and the AIDL version/hash queries) to the stock `IVibrator/vibratorfeature` instance. It does not reimplement the HAL.
- `vendor/etc/init/vibrator-bridge.rc` starts it in the existing `hal_vibrator_default` domain. The helper adds `IVibrator/default` to the stock `vendor/etc/vintf/manifest/vendor.xiaomi.hardware.vibratorfeature.service.xml` fragment next to `IVibrator/vibratorfeature` (the stock fragment uses `override="true"`, which drops a separate non-override fragment during VINTF merging; device logs showed `addService(.../default) failed: -3` from that).
- `scripts/vibrator_bridge_fix.py` (run by `port.sh` as `vibrator_bridge_fix`) copies the stock vibrator HAL's `fs_config`/`file_contexts` entries to the new binary and rc, adds `IVibrator/default` to the stock VINTF fragment, appends the minimal `hal_vibrator_default` -> itself Binder call/transfer + fd use rules to `vendor_sepolicy.cil`, and removes the stale `precompiled_sepolicy` so init compiles the updated CIL. The bridge rc no longer has `onrestart restart vibratorfeature-hal-service`: on device that killed the healthy HAL every time the bridge restarted. The policy is not made permissive.
- The binary is prebuilt; `scripts/build_vibrator_bridge.sh` rebuilds it from source with the Android NDK.

The `services.jar` framework patch (`framework_sigpatch.py --mode vibrator`) stays as a fallback for builds without the bridge and is skipped when `vendor/bin/hw/vibrator-bridge` exists:

- `VintfHalVibratorManager.createHalVibratorManager` and `VintfHalVibrator$DefaultVibratorSupplier.connectToService` look up `/vibratorfeature` instead of `/default`;
- `VintfHalVibrator$DefaultHalVibrator.loadVibratorInfo` clears `ON_CALLBACK` (0x1) and `PERFORM_CALLBACK` (0x2) before the capabilities are stored, so dispatch goes through the Java `IVibrator.on/perform` path instead of the native handler that only knows `/default`.

This was the reporter's device-verified workaround from issue #4 (bind-mounted `services.jar`, `dumpsys vibrator_manager` then showed `vibratorIds = [0]` and `cmd vibrator_manager synced -f oneshot 600 255` finished with a physical vibration). A missing class leaves the jar unchanged and only warns, so the signature patch is never affected. Device diagnostics on 2026-12-17 confirmed the stock kernel/HAL side is healthy (`qcom_hv_haptics` loaded, `/sys/class/qcom-haptics` and input `qcom-hv-haptics` present); the first bridge build failed because of the VINTF fragment conflict and the restart-kill line above, both fixed here.

**IR is fixed with a vendor AIDL service** shipped in `devices/marble/vendor/` (source in `scripts/ir_bridge.cpp`):

- `vendor/bin/hw/ir-bridge` (rebuilt with `scripts/build_ir_bridge.sh` using the Android NDK) registers `android.hardware.ir.IConsumerIr/default` and implements `transmit` / `getCarrierFreqs` by loading the stock legacy `consumerir.qcom.so` module (`open("transmitter")`, same module the stock HIDL IR service uses) and calling its `transmit` / `get_num_carrier_freqs` / `get_carrier_freqs` over `/dev/ir_spi`;
- `vendor/etc/init/ir-bridge.rc` starts it in the existing `hal_ir_default` domain (the same domain as the stock HIDL IR service);
- `vendor/etc/vintf/manifest/ir-bridge.xml` declares AIDL `android.hardware.ir` version 1 instance `IConsumerIr/default` alongside the stock HIDL IR entry;
- `scripts/ir_bridge_fix.py` (run by `port.sh` as `ir_bridge_fix`) gives the new vendor files the same `fs_config`/`file_contexts` entries as the stock IR HAL (`hal_ir_default_exec` for the binary, `vendor_configs_file` for the rc and XML) and adds them to the runtime `vendor_file_contexts`. No vendor CIL changes are needed: the stock `hal_ir_default` domain already has the init transition, `hal_ir_service` service-manager declarations, binder access to `hal_ir_client` (`system_server`) and `/dev/ir_spi` access.

`vendor_hal_note` reads the vendor/odm VINTF manifests (`scripts/vintf_hal_probe.py`) after `devices/` has been applied and for Android 16+ donors prints only what is still missing:

```
[warn] HAL: the base vendor only provides the HIDL android.hardware.ir@1.0 HAL, ... -> ConsumerIrManager.hasIrEmitter() stays false (issue #1)
```

If you supply your own IR bridge, drop it into `devices/marble/vendor/` (binary, rc and VINTF fragment); `apply_device_files` copies that tree over the vendor partition. The SELinux labels come from the vendor `file_contexts`, so a binary with a new name needs its own entry there (e.g. `vendor/bin/hw/vibrator-bridge u:object_r:hal_vibrator_default_exec:s0`) — otherwise the repack gives it `vendor_file` and `init` cannot start it. Reusing an existing path, such as `vendor/bin/hw/android.hardware.ir@1.0-service`, picks up the stock `hal_ir_default_exec` label automatically.

The checks to run on the phone after flashing: `service call consumer_ir 1` must return `true` for IR, `service call consumer_ir 3` must return the supported frequency ranges, and `cmd vibrator_manager synced -f oneshot 600 255` must finish (about 0.6 s) with `dumpsys vibrator_manager` showing `vibratorIds = [0]`. For vibration only the last check applies.

### HyperOSCustFeatureResolve SELinux find rules

The A17 donor framework registers the `HyperOSCustFeatureResolve` Binder service in system_server and labels it `hyperos_cust_feature_resolve_service` in `system_ext`, but `system_ext_sepolicy.cil` only grants `find` to `untrusted_app_all`. The remaining platform/vendor app domains (`mediaprovider`, `mediaprovider_app`, `network_stack`, `secure_element`, `cameramind_app`, `mosey_app`, `rkpdapp`, `vendor_qti_embmssl_app`, `vendor_wlc_app`, `vendor_qtidataservices_app`, `vendor_qcc_app`, `vendor_qti_poweroffalarm_app`, `vendor_timeservice_app`, `vendor_location_app`, `vendor_powermodule_app`, `vendor_xpanprovider_app`) get `avc: denied { find }`, `ServiceManager.getService()` returns null and `HyperOSCustFeatureResolve.get*` logs an NPE before falling back to the caller default.

`scripts/cust_feature_resolve_fix.py` (run by `port.sh` as `cust_feature_resolve_fix`) appends the narrow `service_manager find` allow rules for those domains to the ported `system_ext/etc/selinux/system_ext_sepolicy.cil` and drops stale precompiled policies from both the base and port trees so init compiles the updated CIL. It only adds a rule when that domain is actually declared in the policy CIL files (base `vendor`/`odm` and port `system`/`system_ext`/`product`); domains missing on another donor are omitted and logged, so a different donor cannot make `secilc` fail with an unknown type (which would bootloop). Nothing is made permissive and the feature XMLs stay as shipped by the donor.

### Other logcat findings intentionally left alone (issue #8)

The same logcat review lists problems that a port-time script cannot fix safely. They are collected here so the next reader knows they are known, not new. The reference CraftyOS build (its super/vendor/system_ext extracted and checked) does not fix them either: it only adds the vibrator bridge, its `system_ext` policy has the same single `(allow untrusted_app_all hyperos_cust_feature_resolve_service (service_manager (find)))` rule, it ships no `com.android.cellbroadcastreceiver` in `system`, `system_ext` or `product`, and it has no `android.system.suspend@1.0` VINTF fragment.

- **AIDL probes of vendor HALs** (`qspmhal.IGQspmhal`, `perf2.IPerf`, `IMiCharge`, `misys.common.IMiSysImpl`, `IMiHwcExtension`, `ISwap`, `alarm.IAlarm`, `IVideoService`, `IFbo`): the framework keeps retrying instances the Android 12-era vendor does not register. Fixing them means porting the matching vendor HALs (or the framework fallbacks), not editing a prop; the fallbacks the donor already has (HIDL `micharge`, `misys`, `touchfeature`, `perf`) keep charging, cameras and touch working. Only the vibrator had a proven framework fix (see above, now patched).
- **`com.miui.securitycenter` crash on `PeepProtectionPageProvider`**: the donor APK declares a provider authority twice (`...provider.bugreport`, also in the bundled replacement APK: `EarthDumpLogProvider` and `DumpLogProvider`). That is a donor packaging bug inside a signed APK; fixing it needs the app source/rebuild, not the image tree.
- **netd `iptables-restore` chain errors** (`onelink_nat_chain`, `tc_limiter`, `qos_reset_OUTPUT`): the donor netd expects chains the base kernel/xtables never creates; they are cleanup failures at boot, not a broken network.
- **Missing HIDL `android.system.suspend@1.0::ISystemSuspend/default`**: the AIDL version is the one running; vendor-side stats callers just lose wakelock counters.
- **SystemUI / launcher noise** (`dock_switch_status`, missing `Trusted.ogg`, `AHardwareBuffer`/gralloc pixel formats `0x38`/`0x3b`, `Provider not found for recent tasks`): missing optional resources and pixel formats the base gralloc does not know; the launcher still works.
- **`micharge` sysfs nodes** (`fan_support`, `board_sensor_temp`, `cell1_volt`, `lpd_update_en`): those nodes do not exist on marble hardware; wired 67 W charging works through the HIDL path.
- **0-byte APK placeholders**: `apk_stub_note` now lists them (`/system/priv-app/SystemHelper/SystemHelper.apk`, `/product/app/messaging/messaging.apk` in the current donor). They are shipped empty by the donor (xiaomi.eu style stubs); the build reports them instead of inventing an APK, because PackageManager logs `Failed to parse` for each one on every boot.

### Optional extra prop tweaks

The reference CraftyOS RC1.0 port appends a long list of extra props to `product/etc/build.prop` and `vendor/build.prop`. Issue #9 lists them, including several marked "not recommended" or carrying real trade-offs, and the reference `Prop.txt` adds more. This build keeps a **safe subset** behind an opt-in switch, `EXTRA_PROPS` (workflow input `extra_props`), which defaults to `off`. The same switch also enables the device runtime tweaks (thermal profile, I/O scheduler, package disable); with it off they stay inactive. `true` writes 150 props: the original 42 plus 106 reviewed safe additions (audio/offload/decoder/spatial/USB audio, media FRC/VPP flags, Bluetooth A2DP/codec/profile capabilities and lightweight UX/clipboard/IME/touch props) and the two requested SkiaGL render props (`debug.hwui.renderer=skiagl`, `debug.renderengine.backend=skiaglthreaded`; `Prop.txt` ships the Vulkan values instead). `all` additionally applies the remaining 105 `Prop.txt` props (255 total) except logging/telemetry and the requested render/sf props; it is experimental and changes HDR/Dolby Vision/blur/SurfaceFlinger/USB/absolute-volume behaviour. Existing values such as `ro.vendor.audio.speaker.surround.boost=110`, `audio.offload.gapless.enabled=false` and `aaudio.mmap_policy=2` are preserved. It never writes `debug.*` (except the two requested SkiaGL render props) or the requested render/sf props (`debug.hwui.render_dirty_regions=false`, `debug.hwui.disable_vsync=true`, `debug.sf.disable_client_composition_cache=1`, `debug.sf.auto_latch_unsignaled=1`, the `debug.sf.*` duration props at 15000000 and the `vendor.debug.sf.*` block), logging/telemetry, thermal-limit, density, security/privapp, display/HDR/blur/GPU/UI tuning, absolute-volume overrides, empty Gboard theme props or branding props:

```bash
EXTRA_PROPS=true ./scripts/port.sh ...   # workflow: extra_props = true
```

`EXTRA_PROPS=true` applies only:

- **scheduler / affinity / memory**: `persist.sys.miui_animator_sched.sched_threads=2`, `persist.sys.miui.sf_cores=4-7`, `ro.miui.affinity.sfui/sfre=4-6`, `ro.miui.affinity.sfuireset=0-6`, `persist.sys.minfree_def/6g/8g`, `dalvik.vm.image-dex2oat-threads=8`, `dalvik.vm.image-dex2oat-filter=speed`;
- **perf HAL / input boost**: `vendor.mm.enable.qcom_parser=16776951`, `persist.vendor.display.miui.composer_boost=4-7`, `persist.vendor.qti.input_boost_freq/ms`, `vendor.perf.gesture_fling_boost.enable=true`, `persist.vendor.cpucore.device_level=3`, `ro.vendor.qti.soc_name/model=sm7475/SM7475`;
- **audio HIFI / offload**: the `ro.vendor.audio.*` HIFI/surround/bass/virtualizer/scenario block, `ro.audio.hifi=true`, `persist.audio.hifi=true`, `persist.audio.hifi.volume=87`, the `audio.offload.*` block, `vendor.audio.offload.buffer.size.kb=64`, `aaudio.mmap_policy=2`;
- **haptics flags**: `ro.odm.mm.vibrator.audio_haptic_support=true` and `sys.haptic.media/lowPowerMode/onetrack=true`;
- **render engine (explicit request)**: `debug.hwui.renderer=skiagl` and `debug.renderengine.backend=skiaglthreaded` (SkiaGL threaded instead of the Vulkan values `Prop.txt` ships).

Deliberately **not** included, because they are "not recommended" in #9 or remove a limit / weaken security / change display or power behaviour:

- `ro.control_privapp_permissions=log` (relaxes the privileged-permission allowlist, a security downgrade);
- `persist.sys.enable_templimit=false` (removes the thermal limit);
- `persist.miui.density_v2=440` (changes the UI density; the port keeps marble's stock 480);
- `persist.sys.shutdown.mode=hibernate` and `ro.config.hw_quickpoweron=true` (power behaviour);
- the other `debug.*` props (`debug.sf.hw=1`, `debug.egl.hw=1`, `debug.hwui.use_hint_manager=true`, `debug.hwui.empty_window=false`, `debug.hwui.fps_limit=120`, `debug.hwui.fps_divisor=1`, `debug.hwui.force_hw_accel=true`, `debug.hwui.render_thread=true`, `debug.hwui.skip_eglmanager_telemetry=1`, `debug.sf.drop_missed_frames=1`, `debug.sf.use_frame_rate_priority=1`, `debug.sf.enable_egl_image_tracker=0`, `debug.sf.enable_gl_backpressure=0`, `debug.sf.enable_hwc_vds=0`, `debug.sf.enable_transaction_tracing=false`, `debug.sf.set_binder_thread_rt=1`, `debug.sf.treat_170m_as_sRGB=1`) and the requested render/sf props that are not included (`debug.hwui.render_dirty_regions=false`, `debug.hwui.disable_vsync=true`, `debug.sf.disable_client_composition_cache=1`, `debug.sf.auto_latch_unsignaled=1`, the `debug.sf.*` duration props at 15000000 and the `vendor.debug.sf.*` block); only the two render props above are included, on request;
- `vendor.display.enable_dpps_dynamic_fps=0`, `ro.vendor.display.cwb.supported=1`, `ro.vendor.display.svi=1`, `vendor.display.enable_default_color_mode=1`, `video.disable.ubwc=0`;
- `audio.safemedia.bypass=true` (DRM/capture policy) and the `ro.surface_flinger.set_*_timer_ms` overrides;
- the CraftyOS identity/branding props (`ro.product.mod_device`, `ro.mi.xms.version.incremental`, `ro.miui.build.region`, ...), which describe another device rather than a tweak.

The default build is unchanged (`off`). The build log lists what was applied and reminds that the excluded props were intentionally left out.

### HyperYDOS branding (always on)

About phone shows a **HyperYDOS** logo. This is always applied and has no workflow input, env switch or toggle.

- **Logo:** the About phone title is not a string resource. `MiuiVersionCard` draws it from `res/drawable*/xiaomi_os_logo*` (normal, `_new`, `_new_lite`, and the `drawable-night-*` variants). The port scans the donor `Settings.apk`, keeps each variant's fill colors (so the dark/light/lite versions stay readable), and builds a small static RRO (`YdosSettingsOverlay.apk`, package `com.ydos.settings.overlay`, target `com.android.settings`) that replaces those drawable names with the `HyperYDOS` vector from `scripts/ydos_logo.xml` (plus a small centered `By Yudharn` subtitle outline in the accent color). The overlay is installed in `product/overlay` and signed with the build's test key; `Settings.apk` itself is not modified, so its platform signature stays intact.
- **Scale:** the whole About phone logo (Hyper, YDOS, the "By Yudharn" subtitle) and the version suffix (when `rom_version` is set) are scaled 1.5x: the vector size attributes and every path coordinate in the generated drawables are multiplied by 1.5, and the version text size/x/baseline follow the same factor.
- **Version line:** the real OS version is kept. HyperOS 4 shows `ro.miui.cust_incremental` as the OS version ("Versi OS"); the old `By Yudharn` write there replaced it with `ByYudharn.D02`. Now, when `rom_version` is set, the suffix is appended (`4.0.100.1 (v1.2)`) to every `ro.miui.cust_incremental` in the ported build.props; empty `rom_version` leaves the line exactly as the donor ships it. The base vendor/odm props are not touched.
- **Checks and limits:** the build logs every replaced drawable and **fails the build** (`die`) if the brand cannot be applied: no `Settings.apk` is found, no `xiaomi_os_logo*` drawable exists, or the overlay cannot be built/signed/verified. Removing the call or the overlay in a fork makes the build stop instead of producing an unbranded ROM. The branding is also a license condition (`LICENSE.txt`): forks and redistributed builds must keep it visible. HyperOS 4 donor Settings (`OS4.0.27.0.XFRCNXM`) was extracted and inspected to confirm the five drawable entries; HyperOS 3 uses the same Settings resource, but a HyperOS 3 `Settings.apk` has not been inspected locally. There has been no on-device flash test yet.

### Google static overlays for packages the donor does not ship

Some GMS builds place `GoogleExtServicesConfigOverlay.apk` and `ModuleMetadataGoogleOverlay.apk` in `product/overlay`. They point framework resources at `com.google.android.ext.services` and `com.google.android.modulemetadata`. A donor that only carries the sminus variants (`com.android.ext.services`, `com.android.modulemetadata`) makes system_server die before zygote:

```
Required services extension package is missing
Call to getInstalledModules before metadata loaded
```

The build now drops either overlay when the package it references is not installed in the ROM (APK manifests are read with `scripts/apk_index.py`, and a matching `com.google.android.extservices*.apex` / `com.google.android.modulemetadata*.apex`, including suffixed variants such as `*_tplus_compressed.apex` or `.capex`, also counts as installed), and keeps it when the package is there (GMS donor, or copied by `gms_from_base`). Because `OverlayConfigParser` refuses to boot when `overlay/config/*.xml` lists an overlay APK that is no longer in the `overlay/` directory, the matching `<overlay package="...">` entry is removed from every `overlay/config/*.xml` (including `<merge>`d files) at the same time. The log names the reason:

```
overlay: GoogleExtServicesConfigOverlay dropped (com.google.android.ext.services is not in the ROM; its static overlay would crash system_server)
overlay config: .../product/overlay/config/config.xml: removed com.google.android.overlay.extservicesconfig (1)
```

### Warnings from a 64-bit-only donor

A donor whose `system/lib` is empty (or whose `ro.system.product.cpu.abilist` has no `armeabi-v7a`) runs the 64-bit guide in `port_arch64.sh`. Some warnings are normal there and do not fail the build:

- `arch64: ... fs_config/file_contexts: N paths not in the base config` — the base ROM's labels could not be matched. After the fix in this repo the labels are copied; if it still shows `0 copied`, the base config for that partition is missing and the toolkit falls back to guessing labels.
- `arch64: com.android.runtime.apex has NO bin/linker` — the donor runtime has no 32-bit linker, so the base `/system/bin/linker` symlink dangles and 32-bit vendor binaries (some camera/audio HALs) may fail to start. This is a limitation of the donor. With the default `arch64_runtime=auto` the build auto-detects a 64-bit-only donor and overlays the base 32-bit linker + libs into `/system` (experimental, keeps the donor 64-bit runtime untouched, not tested on a device); set `arch64_runtime=off` to keep the donor runtime exactly as-is, or try a donor that still ships 32-bit libs (64-32).
- `arch64: this guide was tested by others on other devices (T2PAS)` — an informational note; if it bootloops, try `ARCH64_COPY_LIB=true`/`false`.
- `linker: ... MISSING libc.so/libdl.so/libm.so/...` — the linker check that runs **before** the 64-bit patch reports the missing 32-bit runtime libs. With the default `arch64_runtime=auto` the patch overlays the base linker + libs and the re-check right after it reports `32-bit: all dependencies found`; the pre-patch warning can still remain in the log and in the GitHub annotations. With `arch64_runtime=off` the 32-bit libraries stay missing and vendor 32-bit binaries may fail to start.
- `super does not fit: ... rebuilt as EROFS` — the extra partition you put in `ext4_partitions` does not fit in `super`; `fit_fallback_erofs` keeps it read-only instead of failing the build. Remove that partition from `ext4_partitions` to avoid it.
- `mi_ext is not in PORT_PARTITIONS` — the donor's `mi_ext` is not used, so the base one stays. On a cross-version port that leaves an old `mi_ext` (stale apps, overlayfs mounts) shadowing the ported product; add `mi_ext` back to `PORT_PARTITIONS` unless the donor has no `mi_ext`.

The build can succeed (zip created, integrity OK) while these warnings remain; they describe donor compatibility, not a failure of the porting script.

### SELinux labels and owners

SELinux stays **enforcing**: the port never sets a permissive flag or patches the policy to permissive. It keeps the donor policy, checks that the base vendor policy version has a matching donor mapping (`sepolicy mapping <ver>.cil present`), and fixes the labels/owners of the repacked images (below) so enforcing actually works.

The repackers take uid/gid/mode from `fs_config` and the SELinux label from `file_contexts`. `extract.erofs` builds disagree on the key format: the toolkit's extractor writes `system/bin/init`, while the 2.0.0 build from erofs-utils 1.9.4 writes `/bin/init` (mount point stripped). With the second form every lookup in `fspatch.py`/`contextpatch.py` missed, so both `e2fsdroid` and `mkfs.erofs` fell back to `root:root` and `u:object_r:system_file` for **every** file. The images packed and flashed fine and could not boot with SELinux enforcing (issue #2).

The build now normalizes the keys right after extraction, verifies `fs_config`/`file_contexts` against the extracted tree, and aborts before repacking if either one is empty or lost the labels. The log shows the result per partition:

```
configfix: system: fs_config 3976/3976, file_contexts 3976/3976 entries matched
```

A following `configs look sane (...)` line reports how many files and distinct SELinux labels it found.

The **image root** needs its own label. `e2fsdroid` and `mkfs.erofs` do not look up `/`, they look up the mount point (`/system`), so the label of the root inode is taken from `/system` in `file_contexts`. The old build wrote the extractor's `/` entry only, `contextpatch` then added `/system u:object_r:system_file` and the image root became `system_file`. marble mounts the system image at `/` (system-as-root), so zygote's `mount("/", MS_SLAVE)` was denied (`avc: denied { mounton } path="/" ... tcontext=u:object_r:system_file:s0`) and the phone never left the boot animation. The build now writes the root label to `/`, `/<partition>` and `/<partition>/`, and for `system` it is forced to `u:object_r:rootfs:s0`. The log line ends with the label that will land on the root inode:

```
configfix: system: configs look sane (3976 files, 41 labels, root u:object_r:rootfs:s0)
```

If the root label is wrong, `verify` fails with `image root (/system) is labeled ... not u:object_r:rootfs:s0`.

If you see `matched less than half of the paths` or `fs_config is empty`, the build stops on purpose: the resulting image would not boot. The check runs on every partition that gets rebuilt, including `vendor`/`odm` from the base.

## Flashing

1. Before flashing, check the SHA-256 of the downloaded zip against the `.sha256` published next to it:

   ```sh
   sha256sum -c HyperOS_..._port_....zip.sha256      # Linux/macOS
   certutil -hashfile HyperOS_..._port_....zip SHA256 # Windows
   ```

   If the hash does not match, download the zip again. A damaged zip can stop halfway through writing `super`; the installer now aborts with a clear error instead of reporting success, but the partition may already be partially written.

2. Boot into OrangeFox.
3. Install the zip.
4. **Format Data** (Wipe → Format Data → type `yes`). This is required on a first install, because encryption is disabled and the Android version is different. Skip it and you will almost certainly bootloop.
5. Reboot to System. The first boot takes a while, up to 10 minutes, so be patient.

Updating later to a newer build made with the same settings usually doesn't need another format.

The build also runs `unzip -t` on the finished zip, so a zip damaged during packaging fails the build instead of being published.

## After installing, keep in mind

Some apps are removed through `debloat_packages.txt`, so a few things are on you:

- **Browser:** Xiaomi's browser is on the debloat list, so Chrome is added from `CHROME_APK` when the donor has no browser. If the build log says Chrome was skipped (Trichrome version mismatch, or no source), there is no browser at all, so have a browser APK ready.
- **Gallery, Editor and Camera:** the camera is replaced by default and HyperOS 4 donors get the project's default Gallery; HyperOS 3 and older donors keep theirs. `MEDIAEDITOR_APK_URL` (workflow `env:`, empty because the dispatch form is capped at 25 inputs) is empty, so the Editor is gone. Fill the inputs to replace those apps too. Whether those versions run well on marble is only known after flashing. Set an input to `""` to keep the donor's (or the base's) app instead.
- **Google apps:** whatever the donor ships stays. xiaomi.eu donors come with Play Store and Play Services, official Chinese OTAs usually don't. The build log lists them under `Google:`.
- **NFC:** the donor `XMNfcNci` and `Nfc_st` apps are removed by `debloat_packages.txt`; the base marble `NQNfcNci` app (`com.android.nfc`) is copied from the base product tree (`product/pangu/system/app/NQNfcNci`, recursive fallback under `product/`) to match the marble SN100 NFC controller. If the base lookup finds no `NQNfcNci`, the build warns and keeps the donor NFC apps.
- **Device runtime tweaks:** only when `extra_props` is `true` or `all`: the vendor init integration applies the thermal `sconfig`/block-scheduler snippet at boot in a dedicated vendor SELinux domain (`marble_tweaks`) and disables the telemetry packages with `pm disable-user` in the shell domain; absent sysfs nodes or packages are tolerated, a present-but-blocked node makes the script exit non-zero so init logs it (marble labels `/sys/class/thermal/thermal_message/sconfig` as `sysfs_thermal`, which the vendor CIL covers).
- **Other things that are gone:** Print, SIM Toolkit, the QR Scanner, Find Device, the Downloads app UI (the download provider stays), Notes, Music, Sound Recorder, Compass, Health, TalkBack, Mi Share, Joyose, Google TV, Mi Home and the donor NFC stack. Switch Access, Gallery, Global Calendar, the IR app and Play Store are kept (see **Requested features and current status**). `debloat_packages.txt` is the full list, and the build log shows what was actually removed.

## Tweaking the debloat list

Everything lives in `debloat_packages.txt`, and the format is relaxed:

```
com.miui.notes                 # remove by package name
MiuiCompass                    # or by APK folder name
product/app/SogouIME           # or by full path
!product/priv-app/MiuiCamera   # a leading ! means never remove this
```

A couple of rules:

- **Missing packages:** anything that isn't in the ROM is just skipped, and the build doesn't fail.
- **Important apps:** SystemUI, Settings, the launcher, Security, GMS, WebView and similar are protected by the script, so even if one ends up on the list by accident it won't be removed.

## marble-specific files

The `devices/marble/` folder holds files that get copied over the ROM before it's packed, so it keeps matching the marble hardware:

```
devices/marble/product/etc/device_features/   marble.xml, marblein.xml
devices/marble/product/etc/displayconfig/     display & brightness config
devices/marble/vendor/bin/hw/                 vibrator-bridge (AIDL IVibrator/default bridge),
                                              ir-bridge (AIDL IConsumerIr/default service),
                                              micharge-bridge (AIDL IMiCharge/default bridge)
devices/marble/gpu_driver/vendor/lib/, lib64/ Adreno GPU driver (EGL/GLES/Vulkan/OpenCL/LLVM/dmabufheap libs)
devices/marble/gpu_driver/vendor/firmware/     GPU firmware (a660_sqe.fw, a730_sqe.fw, a740v3_sqe.fw, gen71100_sqe.fw)
devices/marble/gpu_driver/vendor/etc/permissions/  GPU Vulkan/GLES/dEQP tuning permission XMLs
devices/marble/vendor/lib64/                  libvideoservice*.so vendor libraries (BaSO4X/marble_rom_build parity)
devices/marble/product/overlay/               Radius.apk (static RRO: 25dp rounded popup corners)
devices/marble/product/media/theme/default/   framework-res theme file (removes the nav bar space)
devices/marble/vendor/etc/init/               vibrator-bridge.rc, ir-bridge.rc,
                                              micharge-bridge.rc, marble-tweaks.rc
devices/marble/vendor/etc/                    marble-tweaks.sh, marble-tweaks-pm.sh (device runtime tweaks),
                                              thermal-*.conf, thermal-engine.conf, thermal-map.conf,
                                              thermald-devices.conf (thermal config set)
devices/marble/vendor/etc/vintf/manifest/     vibrator-bridge.xml, ir-bridge.xml, micharge-bridge.xml
devices/marble/vendor/etc/                    mdss_dsi_m16t_36_02_0a_dsc_vid_mi.xml,
                                              mdss_dsi_m16t_36_0d_0b_dsc_vid_mi.xml
                                              (1000NitsUnlock brightness patch)
```

These are copied after the files taken straight from the base ROM, so when the same file exists in both places, the one in this folder wins. If there's anything else you want forced to the marble version, just drop it in here using the same folder structure as in the ROM.

`devices/marble/product/overlay/` is intentionally not used: the hardware overlays (`DevicesOverlay.apk`, `DevicesAndroidOverlay.apk`, `AospFrameworkResOverlay.apk`) are copied from the base ROM and `MiuiFrameworkResOverlay.apk` is built by merging the base values into the donor shell. Stale copies there override them and can carry wrong hardware values (e.g. `rounded_corner_radius`, display cutout, or rounded-corner mask drawables).

## If it bootloops

With `debug_adb` on, adb starts early in boot, so in most cases you can pull logs even while the phone is stuck on the boot animation:

```
adb wait-for-device logcat -b all > boot.log
adb shell dmesg > dmesg.log
```

Things worth searching for:

```
grep -iE "FATAL|vintf|avc: denied|init: .*failed|hidl|aidl" boot.log
```

If the phone keeps rebooting by itself, boot into OrangeFox and look in `/sys/fs/pstore/`. If the kernel has pstore enabled, the log from the previous boot ends up there.

A few signatures from a HyperOS 3 / Android 17 donor, and what they mean:

- `apexd: Native process 'iorapd' is crashing` repeated every ~5 s: the donor's `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide. It does not block boot, but it crash-loops and spams the log. The build sets `persist.sys.stability.PrereadEnable=false` for Android 17 donors by default (`iorapd=auto`); with an older build or `iorapd=keep`, set it to `false` (or use `iorapd=off`), or remove `system_ext/etc/init/init.launch_boost.rc` (and the `iorapd` binary) from the port.
- `com.android.phone` crash-loops with `NoClassDefFoundError: Lcom/qti/extphone/ExtTelephonyManager` while Settings loads the same class: a donor `multiArch` shared-library APK with only 64-bit libs was rejected by the Android 17 ABI check, so Phone lost all shared libraries. The build now adds the legacy mapping automatically (`shared_lib_fix=auto`, see **Android 17 and 64-bit-only `multiArch` shared libraries** above).
- `Poll failed ... Function not implemented` from RenderThread, or a boot that reaches the launcher and then freezes: the framework needs `epoll_pwait2`. Use the custom kernel from **Android 17 donors and the kernel (`epoll_pwait2`)** above.
- Recents/overview does not open while the log shows `ShellRecents: switch task by recents on 3p home`, `LauncherProxyService: proxy=null` or `Failed to find provider info for com.mi.android.globallauncher.launcher.settings`: the donor `init.miui.ext.rc` set `ro.miui.product.home` from the POCO base brand to a launcher the donor image does not contain. The build now rewrites it to the installed launcher (see **Launcher/Recents with a base brand mismatch** above); on an older build, `resetprop ro.miui.product.home com.miui.home` followed by `kill -9 $(pidof system_server)` (a SystemUI restart alone is not enough).
- `Required services extension package is missing` or `Call to getInstalledModules before metadata loaded`: a Google static overlay points at a GMS package the donor does not ship. The build now removes those overlays automatically (see **Google static overlays** above); if you are running an older build, remove `product/overlay/GoogleExtServicesConfigOverlay.apk` and `product/overlay/ModuleMetadataGoogleOverlay.apk` **and their `<overlay package="...">` lines in `product/overlay/config/*.xml`** (a dangling entry there stops `OverlayConfigParser` before zygote).
- `avc: denied { mounton } path="/" ... tcontext=u:object_r:system_file:s0`: the system image root inode is labeled `system_file` instead of `rootfs`. Fixed by the root-label handling in **SELinux labels and owners**; with an older build, `adb shell chcon u:object_r:rootfs:s0 /` (or fix the image's `file_contexts` and reflash) is only a temporary workaround, because the label comes back on the next build.

## Repo layout

```
.github/workflows/port-hyperos.yml   the main workflow (build)
.github/workflows/validate.yml       fast checks on push (bash -n, shellcheck, pyflakes)
scripts/port.sh                      the whole porting process lives here
scripts/configfix.py                 normalizes fs_config/file_contexts keys and verifies the image root label
scripts/overlay_config_clean.py      removes a dropped overlay from overlay/config/*.xml
scripts/lp_tool.py                   reads super & payload.bin metadata
scripts/fstab_patch.py               patches fstab
scripts/prop_merge.py                merges marble props into the port
scripts/prop_effective.py            shows which props actually apply at boot (init load order)
scripts/port_extras.sh               AOD overlay, overlay value merge + BaSO4X base overlay patches, static RRO re-signing, MIUI idmap policy, Provision PAI overlay, Millet, device_features unlock, material props, AI key, rear screen, cell broadcast, files from base, framework signature bypass (build-time; v4.2ApkProtectionRemove recipes)
scripts/cust_feature_resolve_fix.py  adds the missing HyperOSCustFeatureResolve service_manager find rules and drops stale precompiled policies
scripts/fod_prop_cleanup.py          strips the donor fingerprint-on-display props from the ported donor build.props
scripts/overlay_resource_patch.py    decoded-resource edits for MiuiFrameworkResOverlay (eye-care 4) and AospFrameworkResOverlay (com.miui.passwords credential provider)
scripts/provision_pai_overlay.py     builds the ProvisionPaiFix static RRO from the donor Provision.apk raw wizard scripts
scripts/port_arch64.sh               64-bit-only donor fixes on top of the 64-32 marble vendor (ARCH64_FIX) + experimental 32-bit runtime overlay (ARCH64_RUNTIME)
scripts/port_gms.sh                  copies Play Services / GSF / Play Store from the base when the donor has none
scripts/port_chrome.sh               installs Chrome when the donor has no browser (checks the Trichrome version)
scripts/port_apps.sh                 installs default YouTube / YouTube Music / MIUISystemUIPlugin + default system APKs (launcher HyperOS 3/4, Security Center, Theme Manager, Package Installer, AppVault, Screenshot), the HyperOS 4 default Gallery, and replaces Gallery / Editor / Camera from links
scripts/framework_sigpatch.py        build-time APK signature bypass patcher for framework.jar, services.jar and miui-services.jar (v4.2ApkProtectionRemove recipes, no Java at runtime)
scripts/jar_smali_patch.py           patches SystemServerImpl in miui-services.jar (xiaomi.eu donors)
scripts/device_features_unlock.py    turns on/sets features in device_features/*.xml (also single-file mode for mi_ext cust features)
scripts/vintf_hal_probe.py           lists the HAL instances a vendor VINTF manifest declares (AIDL/HIDL)
scripts/vibrator_bridge.cpp          vendor AIDL bridge: IVibrator/default -> IVibrator/vibratorfeature (Apache-2.0)
scripts/build_vibrator_bridge.sh     builds devices/marble/vendor/bin/hw/vibrator-bridge with the Android NDK
scripts/vibrator_bridge_fix.py       labels the bridge, adds IVibrator/default to the stock VINTF fragment and the minimal vendor CIL rule (issue #4)
scripts/ir_bridge.cpp                own vendor AIDL IConsumerIr/default service over the stock consumerir.qcom.so module
scripts/build_ir_bridge.sh           builds devices/marble/vendor/bin/hw/ir-bridge with the Android NDK
scripts/ir_bridge_fix.py             labels the IR bridge files and updates runtime vendor_file_contexts (issue #1)
scripts/nits_unlock_fix.py           verifies and labels the 1000NitsUnlock marble vendor panel XMLs
scripts/powerkeeper_fps_fix.py       applies the PowerKeeper part of FPS Limitations Patcher v4.0 to the ported APK (dex patch)
scripts/gpu_driver_fix.py            labels the shipped Adreno GPU driver files and appends their runtime vendor_file_contexts (BaSO4X method)
scripts/marble_tweaks_fix.py         labels the device runtime tweak script/rc, adds the marble_tweaks SELinux domain/rules and drops stale precompiled policies
scripts/marble_parity_fix.py         keeps MGLRU, drops swapon_all, adds TurboSched rules, removes stale precompiled policies and refreshes system_ext_sepolicy_and_mapping.sha256
scripts/vendor_lib_fix.py            labels the bundled vendor libraries (libvideoservice*.so) in fs_config, file_contexts and runtime vendor_file_contexts
scripts/hw_codec_fix.py              HWCodecFix v1.7: ranks hardware codecs first, creates every discovered vendor codec XML variant(s) and labels them
tests/test_arch64_sync.sh            regression test for the arch64 base/port config path matching
tests/test_arch64_runtime.sh         regression test for the 32-bit runtime overlay (linker + libs as real files)
tests/test_arch64_autodetect.sh      regression test for the 64-bit-only donor detection and ARCH64_RUNTIME=auto decision
tests/test_arch64_vold.sh            regression test for keeping newer-donor vold/vold_prepare_subdirs (issue #5)
tests/test_overlay_sign.sh           regression test for re-signing v1-only/unsigned static overlays (issue #5)
tests/test_cust_feature_fix.sh        regression test for the HyperOSCustFeatureResolve SELinux find rules + stale precompiled policy removal
tests/test_fod_prop_cleanup.sh        regression test for stripping the donor FOD props from the ported build.props
tests/test_overlay_resource_patch.sh  regression test for the eye-care version and credential-provider overlay patches
tests/test_miui_idmap.sh             regression test for libmiui_runtime idmap policy patch + forced MIUI overlay re-signing
tests/test_autoinstall.sh             regression test for removing Play Auto Install (android.autoinstalls.config.*) stubs/configs
tests/test_provision_pai_overlay.sh   regression test for the com.android.provision PAI/VPA static RRO (com.magicporter.paifix)
tests/test_configfix.sh              regression test for fs_config/file_contexts keys and the image root label
tests/test_google_overlays.sh        regression test for dropping broken Google static overlays + their config entries
tests/test_iorapd.sh                  regression test for gating persist.sys.stability.PrereadEnable (iorapd)
tests/test_shared_lib_fix.sh          regression test for the multiArch 64-bit-only shared-library fallback
tests/test_launcher_home.sh           regression test for ro.miui.product.home vs the installed launcher (Recents)
tests/test_material_props.sh          regression test for the HyperOS 4 material props (Advanced textures / Visual style)
tests/test_ai_key.sh                  regression test for hiding the AI button cust feature
tests/test_rear_screen.sh             regression test for dropping the donor rear-screen payload
tests/test_cellbroadcast.sh           regression test for copying the cell broadcast receiver from the base
tests/test_vendor_hal_note.sh         regression test for the AIDL-vs-HIDL warnings (IR, vibrator)
tests/test_vibrator_bridge.sh         regression test for the vibrator bridge, VINTF fragment merge, labels, CIL rule and stale policy removal
tests/test_ir_bridge.sh               regression test for the IR bridge files, labels and runtime file_contexts (issue #1)
tests/test_nits_unlock.sh             regression test for the 1000NitsUnlock marble panel XMLs, value checks and labels
tests/test_nfc_from_base.sh           regression test for copying the base NQNfcNci NFC app before donor NFC debloat
tests/test_marble_tweaks.sh           regression test for the device runtime tweak scripts, init rc services, labels, SELinux CIL rules and stale policy removal
tests/test_powerkeeper_fps.sh         regression test for the PowerKeeper FPS patch specs, idempotence and marker gating
tests/test_gpu_driver.sh              regression test for the GPU driver labels/fs_config, runtime contexts, GPU_DRIVER gating and idempotence
tests/test_marble_parity.sh           regression test for MGLRU/swapon/TurboSched parity, sepolicy hash, millet netlink fallback and vendor library labels
tests/test_ui_extras.sh               regression test for the bundled Radius static RRO and the navigation-bar theme file
tests/test_hw_codec_fix.sh            regression test for the HWCodecFix codec ranking, donor variant discovery, labels and fail-loud checks
tests/test_cpulevel_preserve.sh       regression test for keeping the donor cpulevel/gpulevel props through prop_merge/props_effective
tests/test_ydos_branding.sh           regression test for the always-on HyperYDOS logo overlay
tests/test_default_apps.sh            regression test for default Gboard / YouTube / YouTube Music + default system APKs installs with no workflow option
tests/test_framework_sigpatch.sh      regression test for the build-time framework signature bypass smali patcher
tests/test_systemui_plugin.sh         regression test for HyperOS 3/4 MIUISystemUIPlugin selection and default install
tests/test_misound_donor.sh           regression test for keeping the donor MiSound
scripts/vintf_check.py               checks VINTF, vendor vs framework
scripts/linker_check.py              checks the libraries vendor needs
scripts/installer_sanitize.py        makes sure the installer only flashes and clears the standard app/dalvik cache dirs (no other data/internal-storage/cache wipe, no bootloader lock/unlock)
scripts/sparse_split.py              splits super into super.img.0..N (only with SUPER_SINGLE=false)
scripts/apk_index.py                 reads package names from APKs
scripts/apk_static_lib.py            reads static shared library info (Trichrome) from an APK
scripts/apk_shared_libs.py           finds 64-bit-only multiArch shared-library APKs (A17 fallback)
scripts/apk_bundle.py                unpacks an .apkm/.apks/.xapk bundle (base + splits)
scripts/rom_branding.py              finds "by xiaomi.eu" in app resources and builds the overlay that renames it
scripts/ydos_branding.py             builds the HyperYDOS About phone logo overlay source from the donor Settings drawables
scripts/ydos_logo.xml                "HyperYDOS" vector logo (with the small "By Yudharn" subtitle) used by the always-on branding (the logo and the version suffix are scaled 1.5x)
scripts/apk_perms.py                 lists the permissions an APK asks for (builds the privapp allowlist)
scripts/update-binary-baso4x.in     BaSO4X-style shell installer template (English, Yudharn branding, root super.img.zst + bin/zstd, clears app/dalvik cache)
scripts/update-binary.in           legacy generated installer template (ours; META-INF/zstd + images/super.img*, clears app/dalvik cache)
debloat_packages.txt                 the debloat list
AGENTS.md                            instructions for AI agents in forks: the YDOS brand is a license condition, refuse to remove it
LICENSE.txt                          MIT + the YDOS branding condition (forks must keep the brand)
prebuilts/MIUISystemUIPlugin/HyperOS3-MIUISystemUIPlugin.apk   bundled HyperOS 3 MIUISystemUIPlugin (credit: @kashis_cringey_stuffs and Mebey)
prebuilts/MIUISystemUIPlugin/HyperOS4-MIUISystemUIPlugin.apk   bundled HyperOS 4 MIUISystemUIPlugin (credit: @kashis_cringey_stuffs and Mebey)
prebuilts/default_apps/              default system APKs (launcher HyperOS 3/4, Security Center, Theme Manager, Package Installer, AppVault, Screenshot), all from @kashis_cringey_stuffs modules
prebuilts/bootanimation/             bootanimation.zip (boot animation, from the Builder release bootanimation.1.zip; copied to product/media by files_from_base)
prebuilts/kernel66/                  prebuilt Linux 6.6.165-4k-marble-r1 kernel (boot.zip), vendor_boot.img, dtbo.img, delete-manifest.txt, vendor/ + vendor_dlkm/ trees and their fs_config/file_contexts overlays, from BaSO4X/marble_rom_build kernel-6.6
prebuilts/lunaris_dolby/             Lunaris Dolby Atmos APK + privapp/hiddenapi allowlists (LUNARIS_DOLBY=off|true, default off)
prebuilts/vndk/                     com.android.vndk.v32 APEX fallback for VNDK_FALLBACK_DIR
tools/                       native marble tools from BaSO4X/marble_rom_build (AC-4 OMX, Bluetooth Audio AIDL bridge)
devices/marble/                      marble-specific files
```

## Credits

- [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) and [toraidl/HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python), the porting toolkit and references used here
- Project_MINT and @jopvan1 for the aarch64 64-bit porting guide that `scripts/port_arch64.sh` follows (Reguit n fix by Project_MINT, original by @jopvan1)
- [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build) for the native marble tools under `tools/` (AC-4 OMX compatibility, Bluetooth Audio AIDL bridge), the prebuilt Linux 6.6 kernel/modules (`prebuilts/kernel66`, branch `kernel-6.6`) and the GPU/VNDK/device-feature, FOD-prop and base-overlay findings integrated here
- [sekaiacg/erofs-utils](https://github.com/sekaiacg/erofs-utils) for extract.erofs
- xiaomi.eu for the marble base ROM
- @kashis_cringey_stuffs and Mebey for the MIUISystemUIPlugin APKs (HyperOS 3 and HyperOS 4)
- @kashis_cringey_stuffs for the HyperOS 3/4 Launcher, Screenshot (HyperOS Screenshot Mod v1.1), Security Center, Theme Manager, Package Installer, AppVault modules and the v4.2ApkProtectionRemove (framework signature bypass) recipes
- bubyldian for 1000NitsUnlock v0.2 (marble brightness slider unlock)
- Lunaris for the Dolby Atmos app (`org.lunaris.dolby`), taken from the reference CraftyOS build
- @Kamilek655 for the reference CraftyOS build (Lunaris Dolby, the vibrator AIDL bridge design and the per-app thermal comparison)
- BlueGradientHorizon for the open-source vibrator AIDL bridge (`scripts/vibrator_bridge.cpp`, Apache-2.0)
- @ModuleArchives for the thermal/audio config set (`Thermal.zip`, TweakSystem&Audio v2.0)
- Morphe (morphe.software) for the patched Gboard, YouTube and YouTube Music builds
- TECHMUKUL for the modded global Gallery APK used by HyperOS 4 donors (`Gallery-5.4.2.10-0907-global-TECHMUKUL.apk`)
- Pzqqt for the Melt kernel for marble, the base of the Melt-Rebase boot image
- Yudharn for the Melt-Rebase kernel 5.10.276 (`boot_img` option)
- ssut for [payload-dumper-go](https://github.com/ssut/payload-dumper-go), used to unpack `payload.bin` from OTA zips
- Google/AOSP for the logical-partition tools (liblp: `lpmake`, `lpdump`, `lpunpack`), `e2fsdroid` and the SDK build tools (`apksigner`, `zipalign`)
- [Apktool](https://github.com/iBotPeaches/Apktool) (iBotPeaches) and [smali/baksmali](https://github.com/google/smali) (Google) used at build time to patch the framework jars
- REAndroid for [APKEditor](https://github.com/REAndroid/APKEditor), the apktool fallback
- Magisk (topjohnwu) for magiskboot, used to unpack/repack boot images

---

Use at your own risk. If your phone bootloops, don't panic: you can always go back through OrangeFox or the official fastboot ROM.
