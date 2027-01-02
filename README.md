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

A GitHub Actions workflow that ports HyperOS from other Xiaomi phones to the POCO F5 (marble). Paste the ROM links, hit Run, wait about 30 minutes, and download the zip. Output: a flashable zip for OrangeFox, with contents and layout following the xiaomi.eu ROM.

> **This is still a TEST build.** Porting across Android versions always carries a risk of bootloops or broken features. Back up anything important first, and make sure you know how to get back to your previous ROM.

## Prerequisites

- A POCO F5 (marble) with an unlocked bootloader and a working custom recovery (OrangeFox or TWRP).
- A base ROM whose firmware anti-rollback is not older than the phone's (`fastboot getvar anti`).
- A way back: the official marble fastboot ROM (MiFlash) or a full backup, in case the port does not boot.

## How it works

The ported ROM is assembled from two ROMs:

- **Base (marble):** the xiaomi.eu marble ROM. Everything tied to the hardware comes from here: firmware, `vendor`, `odm`, `vendor_dlkm`, `vendor_boot`, `dtbo`.
- **Donor:** HyperOS from another phone, e.g. the REDMI K90 (annibale) on Android 17. The UI and the system come from here: `system`, `system_ext`, `product`, `mi_ext`.

After merging them, `scripts/port.sh` patches the parts that usually stop a port from booting:

- **Props:** build.prop is adjusted for marble (codename, model, density, audio/Bluetooth props from the base). The donor's `persist.sys.computility.cpulevel` and `gpulevel` are always kept.
- **Fingerprint:** the donor's fingerprint-on-display flags are stripped so marble's stock vendor settings win.
- **Device files:** `device_features`, `displayconfig`, the device overlays and MiuiCamera are taken from marble, not the donor (the camera is then replaced by the `camera_apk_url` input).
- **1000NitsUnlock:** the marble panel XMLs from `1000NitsUnlock-v0.2.zip` (bubyldian) are shipped into the vendor tree.
- **HWCodecFix v1.7:** `c2.qti` hardware decoders are ranked first, software decoders last, and every discovered `media_codecs<variant>.xml` is created with the right fs_config/SELinux labels.
- **Bluetooth Audio AIDL bridge:** builds the Android 17 AIDL V3 service, LHDC v5 companion, capture metadata, marble HCI, spatial audio, SIM-call wrappers and the HIDL 2.1 provider from `tools/bluetooth_audio_aidl_bridge/`. Patches `images/bluetooth.img` in place, installs the profile and writes the A2DP/aptX/LDAC, MIHC-off, host LE Audio and spatial props only when the bridge is installed.
- **GPU stability:** the Vulkan `hwservicemanager_prop` SELinux rule and the Android 17 composer `vendor_displayfeature_prop` rule are always applied when the policy declares their types. KGSL preemption is off by default; set `gpu_stability=true` to disable it in the vendor post-boot script.
- **Updater removed:** the donor's updater app would offer OTAs built for another phone, and installing one on marble can brick it.
- **xiaomi.eu donors:** the constructor of `SystemServerImpl` in `miui-services.jar` is emptied so it only calls its parent class; `device_info.json` comes from marble.
- **Anti-rollback:** the zip flashes the base ROM firmware. Run `fastboot getvar anti` on the phone and compare it with the base ROM before flashing; the build fails if the base value is higher.
- **Branding (HyperYDOS, always on):** the About phone logo is replaced with the HyperYDOS overlay. `ro.build.host` defaults to `Yudharn`.
- **VINTF:** `compatibility_matrix.6.xml` from the base system is copied into `/system/etc/vintf/` (the marble vendor is FCM level 6, which Android 17 no longer knows about).
- **Dolby DAX:** `prebuilts/dax-default.xml` replaces every `dax-default.xml` from the base or donor.
- **VNDK:** the VNDK v32 APEX is copied from the base into `/system_ext/apex`.
- **fstab & vbmeta:** encryption is removed, the EXT4 partitions are built writable but mounted read-only by default (`mount_rw=true` mounts them rw at boot; banking apps refuse a rw system partition). Verity is disabled in `vbmeta` and `vbmeta_system`.
- **boot.img:** `boot_img` defaults to `true`, which uses the Melt-Rebase kernel 5.10.276 (backports `epoll_pwait2`, needed by Android 17 donors). `false` keeps the stock marble kernel. `BOOT_IMG` still accepts a URL/path to any other boot.img.
- **Default apps (always installed, no workflow input):** Morphe Gboard, Morphe YouTube, Morphe YouTube Music, the donor-matching MIUISystemUIPlugin APK, and the default system APKs (HyperOS 3/4 launcher, Security Center, Theme Manager, Package Installer, Weather, Calendar, Screen Recorder, AppVault, Screenshot).
- **Google apps from the base:** if the donor has no Play Services, GSF or Play Store (typical for China ROMs), they are copied from the base ROM (`GMS_FROM_BASE=auto`). A GMS Core in the donor's `com.google.android.gmssystem` APEX counts as installed.
- **Chrome fallback:** if the donor has no browser after debloat, Chrome is installed (`BROWSER_FALLBACK=auto`), from `CHROME_APK` or from the base ROM.
- **Framework signature bypass (build-time):** the smali patch recipes from `v4.2ApkProtectionRemove` are applied to `framework.jar`, `services.jar` and `miui-services.jar`, bypassing APK signature verification for updated or sideloaded system apps.
- **Debloat:** unneeded apps are removed based on `debloat_packages.txt`.

### Requested features and current status

| Requested item | Status in this build |
|---|---|
| Fully decrypted & R/W enabled | **Implemented:** encryption/verity are disabled, `rw_mount=true` builds the partitions writable. They boot read-only by default; `mount_rw=true` mounts them rw at boot. |
| Debloated useless China apps | **Implemented:** the default list removes the China/telemetry apps; requested features have explicit keep entries. |
| Restored Accessibility | **Partial:** Switch Access, MIUIAccessibility and com.miui.accessibility are kept. TalkBack is debloated by explicit request. |
| Corepatch & Disabled Flag Secure | **Partial:** the Corepatch equivalent is the build-time framework signature bypass. Disabled Flag Secure is not bundled. |
| Revived Installer (XAPK) | **Implemented:** InstallerX Revived is installed as a privileged app next to Google's package installer. |
| Joyose Peace | **Not bundled:** no patch artifact exists; Joyose is debloated by explicit request. |
| Google Play Store | **Implemented when the donor lacks it:** copied from the base ROM. |
| Gallery + Global Calendar | **Implemented:** the donor Gallery is kept; HyperOS 4 donors get the project's default Gallery. The Global Calendar is installed and the China calendar is removed after a successful install. |
| Delayed notifications fix | **Not implemented:** no notification-delay fix was found in this repo, the donor, or the reference build. |
| Quick Share & Mi Share | **Partial:** GMS/Quick Share comes from the base when missing; Mi Share is debloated by explicit request. |
| Haptics with media playback | **Partial:** the vendor vibrator bridge fixes the `IVibrator/default` path; media-playback haptics are not device-tested. |
| IR Remote | **Implemented:** the bundled vendor AIDL `ir-bridge` exposes the marble HIDL IR HAL. Run `service call consumer_ir` checks after flashing. |
| Theme reset issue | **Partial:** the bundled Theme Manager is always installed; no separate theme-reset patch is bundled. |
| Fingerprint delay | **Not implemented:** no fingerprint-delay prop or tweak exists. |
| Screenshot (Kashi) | **Implemented:** the Kashi Screenshot Mod v1.1 is bundled and installed over the donor app. |
| Stock App Vault (patched) | **Implemented:** the bundled Kashi AppVault is installed with its privapp allowlist. |
| VoLTE status bar icon | **Not implemented:** no VoLTE icon prop/overlay patch is bundled. |
| Extra Dim & corner radius overlay | **Partial:** the base display/framework overlays are copied; no additional Extra Dim overlay is bundled. |
| Enhanced Keyboard + Gboard | **Partial:** Morphe Gboard is installed as the system keyboard; the Kashi Enhanced Keyboard module and iOS emoji resources are not bundled. |

## What's inside the zip

```
META-INF/                 installer: ours (default legacy generated), shell, or base
images/abl.img ... xbl_ramdump.img   marble firmware
images/boot.img           kernel (Melt-Rebase 5.10.276 by default; stock marble when boot_img=false)
images/vendor_boot.img    patched fstab from the base
images/dtbo.img, vbmeta.img, vbmeta_system.img, cust.img
images/super.img          raw super partition (shell/ours when RECOVERY_SUPER=raw)
super.img.zst             compressed super at zip root (shell with RECOVERY_SUPER=zst)
bin/zstd                  arm64 zstd helper used by the shell installer
```

A few things are done this way on purpose:

- **recovery.img is not included**, so the OrangeFox on your phone stays untouched.
- **super is one file** streamed straight to the partition, not 9 sparse chunks.
- **The generated installer flashes and clears app/dalvik cache only.** Any bootloader lock/unlock, format or data/internal-storage wipe command in META-INF is neutralized during the build; if one slips through, the build fails on purpose. A damaged zip stops the super write with a clear error.

## Building

1. Fork or clone this repo.
2. Open the **Actions** tab, pick **Port HyperOS -> marble (Recovery)**, and click **Run workflow**.
3. Fill in the inputs:

| Input | What to put there |
|---|---|
| `base_rom_url` | link to the xiaomi.eu marble recovery zip (sourceforge); its META-INF is reused as the installer |
| `port_rom_url` | link to the donor's full OTA zip (the one with `payload.bin` inside) |
| `ext4_partitions` | default `system system_ext mi_ext vendor odm vendor_dlkm`: these are built as writable EXT4, everything else becomes EROFS (read-only). `product` is left out because EXT4 alone is ~4.9 GB and super would not fit; add it if you really need product rw, but then debloat or drop another partition |
| `installer` | `ours` (default) keeps the legacy generated installer; `shell` builds the generated shell installer (English messages, Yudharn branding, `bin/zstd` + root `super.img.zst` or `images/super.img`); `base` reuses the base ROM's META-INF (base must be a recovery zip). All options are flash-only; `shell`/`ours` clear the standard app/dalvik cache dirs after flashing |
| `arch64_runtime` | `auto` (default) auto-detects a 64-bit-only donor and overlays the base 32-bit linker + libs into `/system` (experimental). `off` keeps the donor runtime untouched. `base32` forces the overlay |
| `shared_lib_fix` | `auto` (default) adds a legacy shared-library mapping for Android 17 donors whose `multiArch` APKs ship only 64-bit libs |
| `iorapd` | `auto` (default) forces `persist.sys.stability.PrereadEnable=false` for Android 17 donors; `keep` leaves the donor value; `off` forces `false` for any donor |
| `material_props` | `auto` (default) writes the HyperOS 4 Advanced textures / Visual style props for Android 16+ donors when the base vendor supports background blur; `true` always, `false` off |
| `extra_props` | `off` (port.sh default; the workflow form defaults to `true`): applies 215 unique props (33 base Extra Prop + 106 from the requested `build.prop` list + 76 audio/Bluetooth props from the `system.prop` list). Battery-draining boost props and `vendor.audio.hal.output.suspend.supported=false` are omitted. `all` is a compatibility alias for `true` |
| `gpu_driver` | `true` (default) applies the bundled Adreno GPU driver over the vendor tree; `false` keeps the base driver |
| `gpu_stability` | `false` (default) keeps the base KGSL preemption; `true` disables it in the vendor post-boot script. The Vulkan `hwservicemanager_prop` and displayfeature `vendor_displayfeature_prop` CIL rules are always applied regardless |
| `display_frame_unlock` | `false` (default) keeps the stock SurfaceFlinger timers; `true` writes the 120 Hz frame-limit props into `product/etc/build.prop` (smoother, more battery) |
| `boot_img` | `true` (default) = the Melt-Rebase boot.img (kernel 5.10.276, `epoll_pwait2` backported). `false` = stock marble kernel, safest for a first flash. `BOOT_IMG` can still point to another boot.img URL/path |
| `camera_apk_url` | MiuiCamera APK to install. The default replaces the donor camera with a working one; empty = keep the base/donor camera |
| `gallery_apk_url` | MiuiGallery APK to install. Empty = HyperOS 4 donors use the project's default Gallery, older donors keep theirs |
| `rom_version` | optional suffix for the output zip name and the About phone OS version line; empty = no suffix |
| `fit_fallback_erofs` | `true` (default) rebuilds the biggest EXT4 partitions as EROFS when super does not fit; `false` fails the build with a clear message |
| `debloat` | extra paths to remove, space separated; can be empty |
| `disable_encryption` | leave it `true` |
| `rw_mount` | `true` by default: the EXT4 partitions are built writable (free space, no shared blocks) |
| `mount_rw` | `false` by default: mount the EXT4 partitions rw at boot; banking apps refuse a rw system partition |
| `debug_adb` | `false` by default (release build). `true` enables adb from boot for logcat during a bootloop: `ro.adb.secure=0` and `persist.sys.usb.config=mtp,adb` in every partition's build.prop, plus an init action that resets stale `persist.*` adb values from `/data/property`, so a dirty flash works too. `ro.debuggable` stays `0` (adb shell, not root). An adb-unlocked build cannot pass Play Protect, so turn it on only when debugging |
| `recovery_img_url` | leave it empty |
| `release_repo` | empty = output goes to Artifacts; `owner/repo` uploads to a Release instead (needs the `RELEASE_TOKEN` secret) |

Additional settings live in the workflow `env:` block (the dispatch form is capped at 25 inputs):

| Setting | Default | What it does |
|---|---|---|
| `EXT4_HEADROOM_MB` | `32` | free space added to every writable EXT4 partition |
| `EXT4_MARGIN_PCT` | `104` | EXT4 image size as a percent of its content; the build retries bigger if too tight |
| `GMS_FROM_BASE` | `auto` | copies Play Services / GSF / Play Store from the base only if the donor lacks them |
| `BROWSER_FALLBACK` | `auto` | installs Chrome only if the donor has no browser after debloat |
| `APPS_FROM_URL` | `true` | installs YouTube/YouTube Music and replaces Gallery/Editor/Camera from the URL inputs (Gboard, MIUISystemUIPlugin and the default system APKs are separate and always installed) |
| `ARCH64_FIX` | `auto` | applies the 64-bit port guide only when the donor is detected 64-bit-only |
| `ARCH64_RUNTIME` | `auto` | inside the 64-bit flow, overlays the base 32-bit linker + libs into `/system`; the workflow input `arch64_runtime` sets this |
| `SHARED_LIB_FIX` | `auto` | legacy shared-library mapping for A17 `multiArch` APKs with only 64-bit libs |
| `HW_CODEC_FIX` | `true` | applies the HWCodecFix v1.7 build-time patch to the vendor codec XMLs; on an Android 17 donor the build fails if no donor-specific variant could be found |
| `NATIVE_MARBLE_TOOLS` | `auto` | runs the native marble tools (Bluetooth Audio AIDL bridge, AC-4 OMX) when the toolchain is available (NDK r27d, Rust `aarch64-linux-android`, 7z, patchelf) |
| `FRAMEWORK_SIGPATCH` | `auto` | build-time APK signature bypass; `true` fails the build when the toolchain is missing |
| `LUNARIS_DOLBY` | `off` | `true` installs Lunaris Dolby Atmos with its privapp/hiddenapi allowlists; its notification-listener binding is a signature permission, so automatic profile switching stays unavailable |

`super_size` is fixed to `9663676416` (marble's super partition size) and `MEDIAEDITOR_APK_URL` is an `env:` setting (empty by default), so the dispatch form stays within the 25-input cap.

4. When it finishes, grab the zip from the **Artifacts** section of the run page. The zip is kept for 90 days; if the build fails, the working logs are uploaded as a separate artifact for 7 days.

If the build fails, open the **Port ROM** step in the log. Every stage has a header (0/7 through 7/7), and the `[warn]` or `[fail]` lines usually point right at the problem.

### When the super partition is full

If stage 6/7 stops with *partitions exceed super capacity*, the log says how many MB are missing. To make it fit:

1. Debloat more (stage 4 of the log lists the 25 largest apps of the donor).
2. Lower `EXT4_HEADROOM_MB` or `EXT4_MARGIN_PCT`.
3. Remove a partition from `ext4_partitions` (`product` is the biggest saving, since EXT4 is much larger than EROFS for it).

## Donor compatibility notes

- **Android 16 donors:** fully supported. All checks (VINTF, VNDK, linker) adapt to whatever is in the donor ROM.
- **Android 17 donors and the kernel (`epoll_pwait2`):** the framework calls `epoll_pwait2`, which the marble stock 5.10 kernel does not provide — RenderThread logs `Poll failed ... Function not implemented` and the boot hangs after the launcher. `boot_img=true` uses the Melt-Rebase 5.10.276 kernel with the syscall backported (a local copy was verified to contain `__arm64_sys_epoll_pwait2`); Glow-Kernel 5.10.265/275 also work. With an Android 16 donor or older, the stock kernel is fine.
- **Android 17 donors and `iorapd`:** `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide, so it crash-loops every ~5 seconds. `iorapd=auto` sets `persist.sys.stability.PrereadEnable=false` for Android 17 donors by default.
- **Android 17 and 64-bit-only `multiArch` shared libraries:** Android 17 rejects a `multiArch` APK that ships only 64-bit libs on the 64-32 marble target, so packages requiring its shared library (e.g. `com.android.phone` needing `continuity_sdk_app`) crash with `NoClassDefFoundError`. `shared_lib_fix=auto` adds a legacy `<library>` mapping in `system_ext/etc/permissions` so the classes are loadable; tested live on a December build (Phone stays up, both SIMs load).

## SELinux

SELinux stays **enforcing** — the port never sets a permissive flag or patches the policy to permissive. It keeps the donor policy, checks that the base vendor policy version has a matching donor mapping, and normalizes `fs_config`/`file_contexts` keys right after extraction, aborting before repacking if either is empty or lost its labels. The log shows the result per partition:

```
configfix: system: fs_config 3976/3976, file_contexts 3976/3976 entries matched
configfix: system: configs look sane (3976 files, 41 labels, root u:object_r:rootfs:s0)
```

The image root needs its own label: marble mounts the system image at `/` (system-as-root), so the root inode is forced to `u:object_r:rootfs:s0`. If it is labeled `system_file` instead, zygote's `mount("/", MS_SLAVE)` is denied and the phone never leaves the boot animation.

## Flashing

1. Before flashing, check the SHA-256 of the downloaded zip against the `.sha256` published next to it:

   ```sh
   sha256sum -c HyperOS_..._port_....zip.sha256      # Linux/macOS
   certutil -hashfile HyperOS_..._port_....zip SHA256 # Windows
   ```

   If the hash does not match, download the zip again. A damaged zip can stop halfway through writing `super`; the installer now aborts with a clear error instead of reporting success.

2. Boot into OrangeFox.
3. Install the zip.
4. **Format Data** (Wipe → Format Data → type `yes`). Required on a first install, because encryption is disabled and the Android version is different. Skip it and you will almost certainly bootloop.
5. Reboot to System. The first boot takes a while, up to 10 minutes.

Updating later to a newer build made with the same settings usually does not need another format. The build also runs `unzip -t` on the finished zip, so a zip damaged during packaging fails the build instead of being published.

## After installing, keep in mind

Some apps are removed through `debloat_packages.txt`, so a few things are on you:

- **Browser:** Xiaomi's browser is on the debloat list, so Chrome is added from `CHROME_APK` when the donor has no browser. If the log says Chrome was skipped (Trichrome version mismatch, or no source), there is no browser at all — have a browser APK ready.
- **Gallery, Editor and Camera:** the camera is replaced by default and HyperOS 4 donors get the project's default Gallery; HyperOS 3 and older donors keep theirs. `MEDIAEDITOR_APK_URL` is empty, so the Editor is gone. Fill the inputs to replace those apps too. Set an input to `""` to keep the donor's (or the base's) app instead.
- **Google apps:** whatever the donor ships stays. xiaomi.eu donors come with Play Store and Play Services, official Chinese OTAs usually don't. The build log lists them under `Google:`.
- **NFC:** the donor `XMNfcNci` and `Nfc_st` apps are removed by the debloat list; the base marble `NQNfcNci` app (`com.android.nfc`) is copied from the base product tree to match the marble SN100 NFC controller. If the base lookup finds no `NQNfcNci`, the build warns and keeps the donor NFC apps.
- **Device runtime tweaks:** disabled and not included, even when `extra_props` is `true`: the thermal `sconfig=0` write, the `mq-deadline` I/O scheduler, the telemetry package disable scripts and the `marble_tweaks` init service/SELinux domain are stripped from the built vendor tree. The source files remain in `devices/marble/vendor/etc` and `scripts/marble_tweaks_fix.py` for reference/tests.
- **Other things that are gone:** Print, SIM Toolkit, the QR Scanner, Find Device, the Downloads app UI (the download provider stays), Notes, Music, Sound Recorder, Compass, Health, TalkBack, Mi Share, Joyose, Google TV, Mi Home, Wallpaper Carousel, Mi Radio, BSGameCenter, TinyGame and the donor NFC stack. Switch Access, Gallery, Global Calendar, Mi Account, the IR app and Play Store are kept. `debloat_packages.txt` is the full list, and the build log shows what was actually removed.

## Tweaking the debloat list

Everything lives in `debloat_packages.txt`, and the format is relaxed:

```
com.miui.notes                 # remove by package name
MiuiCompass                    # or by APK folder name
product/app/SogouIME           # or by full path
!product/priv-app/MiuiCamera   # a leading ! means never remove this
```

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
devices/marble/gpu_driver/vendor/             Adreno GPU driver (EGL/GLES/Vulkan/OpenCL/LLVM/dmabufheap libs),
                                               firmware (a660/a730/a740v3/gen71100 sqe),
                                               Vulkan/GLES/dEQP tuning permission XMLs
devices/marble/vendor/lib64/                  libvideoservice*.so vendor libraries (marble parity)
devices/marble/product/overlay/               Radius.apk (static RRO: 25dp rounded popup corners)
devices/marble/product/media/theme/default/   framework-res theme file (removes the nav bar space)
devices/marble/vendor/etc/init/               vibrator-bridge.rc, ir-bridge.rc, micharge-bridge.rc
devices/marble/vendor/etc/                    thermal-*.conf (ThermalFix67W 67W charging config set),
                                               mdss_dsi_m16t_*_dsc_vid_mi.xml (1000NitsUnlock brightness patch)
devices/marble/vendor/etc/vintf/manifest/     vibrator-bridge.xml, ir-bridge.xml, micharge-bridge.xml
```

These are copied after the files taken straight from the base ROM, so when the same file exists in both places, the one in this folder wins. `devices/marble/product/overlay/` is intentionally not used for the hardware overlays (`DevicesOverlay.apk`, `DevicesAndroidOverlay.apk`, `AospFrameworkResOverlay.apk` are copied from the base ROM, and `MiuiFrameworkResOverlay.apk` is built by merging the base values into the donor shell) — stale copies there can carry wrong hardware values.

## If it bootloops

With `debug_adb` on, adb starts early in boot (also on a dirty flash, because the init action overrides stale `/data/property` values), so in most cases you can pull logs even while the phone is stuck on the boot animation:

```
adb wait-for-device logcat -b all > boot.log
adb shell dmesg > dmesg.log
grep -iE "FATAL|vintf|avc: denied|init: .*failed|hidl|aidl" boot.log
```

If the phone keeps rebooting by itself, boot into OrangeFox and look in `/sys/fs/pstore/` for the log from the previous boot.

Signatures from a HyperOS 3 / Android 17 donor, and what they mean:

| Symptom | Cause | Fix |
|---|---|---|
| `apexd: Native process 'iorapd' is crashing` every ~5 s | `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide | `iorapd=auto` (default) already sets the prop to `false`; with an older build, set `persist.sys.stability.PrereadEnable=false` manually or remove `init.launch_boost.rc` |
| `com.android.phone` crash-loops with `NoClassDefFoundError: Lcom/qti/extphone/ExtTelephonyManager` | a donor `multiArch` shared-library APK with only 64-bit libs was rejected by the Android 17 ABI check | `shared_lib_fix=auto` (default) adds the legacy mapping; on an older build, add the mapping manually |
| `Poll failed ... Function not implemented` from RenderThread, or a boot that reaches the launcher and then freezes | the framework needs `epoll_pwait2` | use the Melt-Rebase kernel (`boot_img=true`) |
| Recents/overview does not open; log shows `ShellRecents: switch task by recents on 3p home` / `LauncherProxyService: proxy=null` | the donor `init.miui.ext.rc` set `ro.miui.product.home` from the POCO base brand to a launcher the donor image does not contain | the build now rewrites it to the installed launcher; on an older build, `resetprop ro.miui.product.home com.miui.home` followed by `kill -9 $(pidof system_server)` |
| `Required services extension package is missing` / `Call to getInstalledModules before metadata loaded` | a Google static overlay points at a GMS package the donor does not ship | the build removes those overlays automatically; on an older build, remove `GoogleExtServicesConfigOverlay.apk` / `ModuleMetadataGoogleOverlay.apk` **and their `<overlay package="...">` lines in `product/overlay/config/*.xml`** |
| `avc: denied { mounton } path="/" ... tcontext=u:object_r:system_file:s0` | the system image root inode is labeled `system_file` instead of `rootfs` | fixed by the root-label handling in **SELinux labels and owners**; on an older build, `adb shell chcon u:object_r:rootfs:s0 /` is only a temporary workaround |

## Repo layout

```
.github/workflows/port-hyperos.yml   the main workflow (build)
.github/workflows/validate.yml        fast checks on push (bash -n, shellcheck, pyflakes)
scripts/port.sh                       the whole porting process lives here
scripts/configfix.py                  normalizes fs_config/file_contexts keys and verifies the image root label
scripts/port_extras.sh                AOD overlay, overlay value merge + base overlay patches, static RRO re-signing,
                                      MIUI idmap policy, Provision PAI overlay, device_features unlock, material props,
                                      AI key, rear screen, cell broadcast, framework signature bypass
scripts/cust_feature_resolve_fix.py   adds the missing HyperOSCustFeatureResolve service_manager find rules
scripts/fod_prop_cleanup.py           strips the donor fingerprint-on-display props
scripts/port_arch64.sh                64-bit-only donor fixes + experimental 32-bit runtime overlay
scripts/port_gms.sh / port_chrome.sh / port_apps.sh   GMS/Chrome/URL app installs
scripts/framework_sigpatch.py         build-time APK signature bypass for framework/services/miui-services jars
scripts/jar_smali_patch.py            patches SystemServerImpl in miui-services.jar (xiaomi.eu donors)
scripts/vibrator_bridge.cpp/.sh       vendor AIDL IVibrator/default bridge (source + NDK build)
scripts/ir_bridge.cpp/.sh             vendor AIDL IConsumerIr/default service over the stock consumerir module
scripts/nits_unlock_fix.py            verifies and labels the 1000NitsUnlock marble panel XMLs
scripts/powerkeeper_fps_fix.py        applies the PowerKeeper part of FPS Limitations Patcher v4.0
scripts/gpu_driver_fix.py             labels the shipped Adreno GPU driver files
scripts/marble_parity_fix.py          keeps MGLRU, drops swapon_all, adds TurboSched rules, refreshes the sepolicy hash
scripts/vendor_lib_fix.py             labels the bundled libvideoservice*.so vendor libraries
scripts/hw_codec_fix.py               HWCodecFix v1.7: ranks hardware codecs first, creates every discovered variant
tests/                                regression tests for all of the above
tools/                                native marble tools (AC-4 OMX, Bluetooth Audio AIDL bridge)
devices/marble/                       marble-specific files
prebuilts/                            default system APKs, MIUISystemUIPlugin (HyperOS 3/4), bootanimation,
                                      DAX default config, Lunaris Dolby, VNDK v32 fallback, HyperYDOS logo
debloat_packages.txt                  the debloat list
LICENSE.txt                           MIT + the YDOS branding condition (forks must keep the brand)
```

## Credits

- [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) and [toraidl/HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python), the porting toolkit and references used here
- Project_MINT and @jopvan1 for the aarch64 64-bit porting guide that `scripts/port_arch64.sh` follows
- [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build) for the native marble tools under `tools/` (AC-4 OMX compatibility, Bluetooth Audio AIDL bridge) and the GPU/VNDK/device-feature, FOD-prop and base-overlay findings integrated here
- [sekaiacg/erofs-utils](https://github.com/sekaiacg/erofs-utils) for extract.erofs
- [Inter](https://github.com/rsms/inter) for the HyperYDOS About phone logo and version text outlines (SIL Open Font License)
- xiaomi.eu for the marble base ROM
- @kashis_cringey_stuffs and Mebey for the MIUISystemUIPlugin APKs, the HyperOS 3/4 Launcher, Screenshot Mod, Security Center, Theme Manager, Package Installer, AppVault modules and the v4.2ApkProtectionRemove (framework signature bypass) recipes
- bubyldian for 1000NitsUnlock v0.2 (marble brightness slider unlock)
- Lunaris for the Dolby Atmos app, taken from the reference CraftyOS build
- @Kamilek655 for the reference CraftyOS build (Lunaris Dolby, the vibrator AIDL bridge design and the per-app thermal comparison)
- BlueGradientHorizon for the open-source vibrator AIDL bridge (Apache-2.0)
- @ModuleArchives for the thermal/audio config set
- Morphe (morphe.software) for the patched Gboard, YouTube and YouTube Music builds
- TECHMUKUL for the modded global Gallery APK used by HyperOS 4 donors
- Pzqqt for the Melt kernel for marble, the base of the Melt-Rebase boot image
- Yudharn for the Melt-Rebase kernel 5.10.276 (`boot_img` option)
- ssut for [payload-dumper-go](https://github.com/ssut/payload-dumper-go), used to unpack `payload.bin` from OTA zips
- Google/AOSP for the logical-partition tools (liblp), `e2fsdroid` and the SDK build tools (`apksigner`, `zipalign`)
- [Apktool](https://github.com/iBotPeaches/Apktool) and [smali/baksmali](https://github.com/google/smali) used at build time to patch the framework jars
- [REAndroid/APKEditor](https://github.com/REAndroid/APKEditor), the apktool fallback
- Magisk (topjohnwu) for magiskboot, used to unpack/repack boot images

---

Use at your own risk. If your phone bootloops, don't panic: you can always go back through OrangeFox or the official fastboot ROM.
