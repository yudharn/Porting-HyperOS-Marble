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

GitHub Actions workflow yang mem-port HyperOS dari HP Xiaomi lain ke POCO F5 (marble). Tinggal paste link ROM, Run, tunggu ±30 menit, download zip. Output: zip flashable via OrangeFox, layout mengikuti ROM xiaomi.eu.

> **Ini masih TEST build.** Port lintas versi Android selalu berisiko bootloop/fitur rusak. Backup dulu, dan pastikan kamu tahu cara balik ke ROM sebelumnya.

## Prasyarat

- POCO F5 (marble) dengan bootloader unlock + custom recovery (OrangeFox/TWRP).
- Base ROM dengan anti-rollback tidak lebih lama dari `fastboot getvar anti` di HP.
- Jalan keluar: official fastboot ROM (MiFlash) atau full backup.

## Cara kerja

ROM hasil port dirakit dari dua ROM:

- **Base (marble):** ROM xiaomi.eu. Semua hal terkait hardware datang dari sini: firmware, `vendor`, `odm`, `vendor_dlkm`, `vendor_boot`, `dtbo`.
- **Donor:** HyperOS dari HP lain (mis. REDMI K90/annibale, Android 17). UI & system datang dari sini: `system`, `system_ext`, `product`, `mi_ext`.

Setelah merge, `scripts/port.sh` patch bagian yang biasanya menghentikan boot:

- **Props:** build.prop disesuaikan untuk marble (codename, model, density, props audio/bluetooth dsb. dari base). `persist.sys.computility.cpulevel` & `gpulevel` dari donor selalu dipertahankan.
- **Fingerprint:** flags FOD donor dihilangkan agar settings vendor marble menang.
- **Device files:** `device_features`, `displayconfig`, overlays & MiuiCamera dari marble, bukan donor (kamera diganti via input `camera_apk_url`).
- **1000NitsUnlock:** panel XML marble dari `1000NitsUnlock-v0.2.zip` (bubyldian) ditautkan ke vendor tree.
- **HWCodecFix v1.7:** decoder `c2.qti` hardware di-rank pertama, decoder software terakhir, semua varian `media_codecs<variant>.xml` dibuat dengan label SELinux yang benar.
- **Bluetooth Audio AIDL bridge:** build AIDL V3 service, LHDC v5, capture-metadata, marble HCI, spatial audio, SIM-call wrappers & HIDL 2.1 provider dari `tools/bluetooth_audio_aidl_bridge/`. Patch `images/bluetooth.img` in-place, install profile + props (A2DP/aptX/LDAC, MIHC-off, host LE Audio, spatial) hanya jika bridge ter-install.
- **GPU stability:** aturan Vulkan SELinux (`hwservicemanager_prop`) & composer Android 17 (`vendor_displayfeature_prop`) selalu diterapkan saat policy deklarasinya ada. Preemption KGSL off by default; aktifkan `gpu_stability=true` untuk menonaktifkan preemption di vendor post-boot script.
- **Updater dihapus:** updater donor menawarkan OTA untuk HP lain → bisa brick.
- **xiaomi.eu donors:** constructor `SystemServerImpl` di `miui-services.jar` dikosongkan; `device_info.json` dari marble.
- **Anti-rollback:** zip flash firmware base. Cek `fastboot getvar anti` sebelum flash; build gagal jika value base lebih tinggi dari phone.
- **Branding HyperYDOS:** logo di About phone (always on, no toggle). `ro.build.host` default `Yudharn`.
- **VINTF:** `compatibility_matrix.6.xml` dari base system disalin ke `/system/etc/vintf/` (marble vendor FCM level 6 tidak dikenal Android 17).
- **Dolby DAX:** `prebuilts/dax-default.xml` menggantikan semua `dax-default.xml` dari base/donor.
- **VNDK:** APEX VNDK v32 disalin dari base ke `/system_ext/apex`.
- **fstab & vbmeta:** encryption dihapus, partisi EXT4 dibuat writable tapi mounted read-only by default (aktifkan `mount_rw=true` untuk rw at boot; banking apps menolak rw system). Verity di-disable di `vbmeta`/`vbmeta_system`.
- **boot.img:** default `boot_img=true` memakai Melt-Rebase kernel 5.10.276 (backport `epoll_pwait2` untuk Android 17 donor). `false` = stock kernel marble.
- **App default:** Gboard, YouTube, YouTube Music (Morphe patched), MIUISystemUIPlugin, default system APKs (launcher HyperOS 3/4, Security Center, Theme Manager, Package Installer, Weather, Calendar, Screen Recorder, AppVault, Screenshot) selalu di-install tanpa workflow input.
- **Google apps:** jika donor tidak punya Play Services/GSF/Play Store, disalin dari base ROM (`GMS_FROM_BASE=auto`).
- **Chrome:** jika donor tidak punya browser setelah debloat, Chrome di-install (`BROWSER_FALLBACK=auto`).
- **Framework signature bypass:** patch build-time dari `v4.2ApkProtectionRemove` diterapkan ke `framework.jar`/`services.jar`/`miui-services.jar` agar APK signature verification bisa di-bypass.
- **Debloat:** aplikasi tidak berguna dihapus berdasarkan `debloat_packages.txt`.

### Status fitur yang diminta

Tabel ini memetakan permintaan fitur HyperOS 4 marble terhadap apa yang build lakukan:

| Item | Status |
|---|---|
| Fully decrypted & R/W | **Implemented:** encryption/verity dihapus, `rw_mount=true` membuat partisi writable. Boot mounted read-only default; `mount_rw=true` untuk rw at boot. |
| Debloat China apps | **Implemented:** default list menghapus apps China/telemetry; fitur yang diminta punya keep entry. |
| Accessibility | **Partial:** Switch Access, MIUIAccessibility, com.miui.accessibility dipertahankan. TalkBack di-debloat. |
| Corepatch & Disabled Flag Secure | **Partial:** Corepatch = framework signature bypass build-time. Disabled Flag Secure tidak di-bundled. |
| Revived Installer (XAPK) | **Implemented:** InstallerX Revived di-install sebagai priv-app. |
| Joyose Peace | **Tidak di-bundled:** tidak ada patch artifact. |
| Google Play Store | **Implemented:** disalin dari base jika donor tidak punya. |
| Gallery + Global Calendar | **Implemented:** Gallery donor dipertahankan, HyperOS 4 donor dapat default Gallery. Global Calendar di-install, China calendar dihapus. |
| Delayed notifications fix | **Not implemented:** tidak ada fix yang ditemukan. |
| Quick Share & Mi Share | **Partial:** GMS dari base; Mi Share di-debloat. |
| Haptics media playback | **Partial:** vibrator bridge memperbaiki IVibrator/default; media haptics belum di-test. |
| IR Remote | **Implemented:** ir-bridge vendor AIDL. Cek `service call consumer_ir` setelah flash. |
| Theme reset | **Partial:** Theme Manager di-install; patch theme-reset tidak di-bundled. |
| Fingerprint delay | **Not implemented:** tidak ada tweak. |
| Screenshot (Kashi) | **Implemented:** Kashi Screenshot mod v1.1 di-bundled. |
| Stock App Vault | **Implemented:** Kashi AppVault di-bundled. |
| VoLTE status bar icon | **Not implemented.** |
| Extra Dim & corner radius | **Partial:** overlays base digunakan; Extra Dim overlay tidak di-bundled. |
| Enhanced Keyboard + Gboard | **Partial:** Gboard di-install; Enhanced Keyboard & iOS emojis tidak di-bundled. |

## Isi zip

```
META-INF/                 installer: ours (default), shell, base, atau ours
images/abl.img ... xbl_ramdump.img   firmware marble
images/boot.img           kernel (Melt-Rebase 5.10.276 default; stock jika boot_img=false)
images/vendor_boot.img    patched fstab
images/dtbo.img, vbmeta.img, vbmeta_system.img, cust.img
images/super.img          raw super (base; shell/ours jika RECOVERY_SUPER=raw)
super.img.zst             compressed super di root zip (shell + RECOVERY_SUPER=zst)
bin/zstd                  helper zstd arm64
```

Catatan:

- **recovery.img tidak termasuk** → OrangeFox di HP tidak tersentuh.
- **super satu file** → di-stream langsung ke partisi, bukan 9 chunk sparse.
- **Installer hanya flash + bersihkan app/dalvik cache** → perintah bootloader lock/unlock, format, atau data wipe lainnya dinetralkan saat build.

## Building

1. Fork/clone repo ini.
2. Buka tab **Actions** → pilih **Port HyperOS -> marble (Recovery)** → **Run workflow**.
3. Isi input:

| Input | Isi |
|---|---|
| `base_rom_url` | Link zip recovery xiaomi.eu marble (sourceforge) |
| `port_rom_url` | Link OTA full donor (dengan `payload.bin`) |
| `ext4_partitions` | Default `system system_ext mi_ext vendor odm vendor_dlkm`. Yang tidak listed jadi EROFS (read-only). `product` tidak default karena ~4.9 GB; tambah jika perlu rw, tapi harus debloat/drop partisi lain |
| `installer` | `ours` (default, legacy generated), `shell` (generated, English, Yudharn branding), `base` (reuse META-INF base, base harus recovery zip) |
| `arch64_runtime` | `auto` (default): deteksi donor 64-bit-only, overlay base 32-bit linker+libs ke `/system` (eksperimental). `off` = donor runtime unchanged. `base32` = force overlay |
| `shared_lib_fix` | `auto` (default) untuk donor API 37+: tambah legacy mapping untuk APK `multiArch` yang hanya punya libs 64-bit |
| `iorapd` | `auto` (default) set `persist.sys.stability.PrereadEnable=false` untuk donor Android 17 |
| `material_props` | `auto` (default) tulis props HyperOS 4 material untuk donor Android 16+ |
| `extra_props` | `off` (default port.sh; workflow default `true`): apply 215 props Extra Prop + audio/Bluetooth |
| `gpu_driver` | `true` (default): apply Adreno GPU driver bundled ke vendor tree |
| `gpu_stability` | `false` (default): preemption KGSL tetap on. `true` disable preemption |
| `display_frame_unlock` | `false` (default): timers SurfaceFlinger stock. `true` pin 120 Hz frame limit |
| `boot_img` | `true` (default) = Melt-Rebase boot.img. `false` = stock marble kernel. Bisa juga URL lain |
| `camera_apk_url` | APK MiuiCamera pengganti. Kosong = pertahankan donor/base camera |
| `gallery_apk_url` | APK MiuiGallery pengganti. Kosong = HyperOS 4 donor pakai default Gallery |
| `rom_version` | Suffix nama zip & About phone version (mis. `v1`) |
| `fit_fallback_erofs` | `true` = rebuild partisi EXT4 terbesar jadi EROFS jika super penuh. `false` = build gagal |
| `debloat` | Path tambahan untuk dihapus, space-separated |
| `disable_encryption` | Biarkan `true` |
| `rw_mount` | `true` default: partisi EXT4 built writable (free space, no shared blocks) |
| `mount_rw` | `false` default: mount rw at boot. Banking apps menolak rw system |
| `debug_adb` | `false` default (release). `true` = adb from boot: `ro.adb.secure=0`, `persist.sys.usb.config=mtp,adb` di semua partisi, init action reset stale persist.* adb values |
| `recovery_img_url` | Biarkan kosong |
| `release_repo` | Kosong = output ke Artifacts. `owner/repo` = upload ke Release (perlu `RELEASE_TOKEN` secret) |

Settings tambahan di workflow `env:` (bukan input form karena limit 25 input GitHub):

| Setting | Default | Fungsi |
|---|---|---|
| `EXT4_HEADROOM_MB` | `32` | Free space per partisi EXT4 writable |
| `EXT4_MARGIN_PCT` | `104` | Ukuran image EXT4 sebagai % konten |
| `MOUNT_RW` | `false` | Set oleh input `mount_rw` |
| `GMS_FROM_BASE` | `auto` | Salin GMS/GSF/Play dari base jika donor tidak punya |
| `BROWSER_FALLBACK` | `auto` | Install Chrome jika donor tidak punya browser |
| `APPS_FROM_URL` | `true` | Install YouTube/YouTube Music & ganti Gallery/Editor/Camera dari URL input |
| `ARCH64_FIX` | `auto` | Apply 64-bit guide jika donor 64-bit-only |
| `HW_CODEC_FIX` | `true` | Apply HWCodecFix v1.7 build-time |
| `NATIVE_MARBLE_TOOLS` | `auto` | Jalankan tools native (BT bridge, AC-4) jika toolchain tersedia |
| `FRAMEWORK_SIGPATCH` | `auto` | Build-time signature bypass |
| `LUNARIS_DOLBY` | `off` | Install Lunaris Dolby Atmos (signature permission, profile switching tidak otomatis) |

4. Tunggu selesai, ambil zip dari **Artifacts**. Zip disimpan 90 hari. Jika gagal, working logs di-upload 7 hari.

Jika build gagal, buka step **Port ROM**. Setiap stage punya header (0/7–7/7); baris `[warn]`/`[fail]` biasanya langsung menunjuk masalah.

### Jika super partition penuh

Jika stage 6/7 berhenti di *partitions exceed super capacity*, log menunjukkan berapa MB kurang. Solusi:

1. Debloat lebih banyak (log daftar 25 app terbesar donor di stage 4).
2. Turunkan `EXT4_HEADROOM_MB` / `EXT4_MARGIN_PCT`.
3. Hapus partisi dari `ext4_partitions` (`product` adalah penghemat terbesar).

## Donor Android 16/17

- **Android 16 donor:** bekerja. Semua check (VINTF, VNDK, linker) adaptif.
- **Android 17 donor + kernel:** framework memanggil `epoll_pwait2` (Linux 5.11+). Marble stock kernel 5.10.236 tidak punya → `Poll failed` di RenderThread, hang setelah launcher. Solusi: `boot_img=true` (Melt-Rebase 5.10.276 dengan backport) atau kernel 5.10 yang sudah backport (mis. Glow-Kernel 5.10.265).
- **Android 17 + iorapd:** `iorapd` butuh `/dev/iorap_dev` yang tidak ada di kernel marble → crash-loop setiap ~5 detik. `iorapd=auto` set prop ke `false` untuk donor A17.
- **Android 17 + multiArch 64-bit-only:** ABI check A17 menolak APK `multiArch=true` yang hanya punya libs 64-bit. `shared_lib_fix=auto` tambah legacy mapping di `system_ext/etc/permissions/`.

## SELinux

SELinux tetap **enforcing** — tidak pernah di-set permissive. Build:

- Normalisasi key `fs_config`/`file_contexts` setelah extraction.
- Verifikasi label per partisi; abort jika config kosong/kurang dari setengah path.
- Label root image dipaksa `u:object_r:rootfs:s0` untuk `system` (marble system-as-root).
- Log: `configfix: system: configs look sane (... files, ... labels, root u:object_r:rootfs:s0)`.

## Flashing

1. **Cek SHA-256** zip vs file `.sha256`:
   ```sh
   sha256sum -c HyperOS_..._port_....zip.sha256   # Linux/macOS
   certutil -hashfile HyperOS_..._port_....zip SHA256  # Windows
   ```
   Jika hash tidak cocok, download ulang.
2. Boot ke OrangeFox.
3. Install zip.
4. **Format Data** (Wipe → Format Data → ketik `yes`). Wajib untuk install pertama (encryption off, versi Android beda). Skip → hampir pasti bootloop.
5. Reboot to System. First boot bisa sampai 10 menit.

Update ke build baru dengan setting sama biasanya tidak perlu format lagi.

## Setelah install, perhatikan

- **Browser:** Xiaomi browser di-debloat. Jika log bilang Chrome di-skip (Trichrome mismatch / tidak ada source), tidak ada browser sama sekali → siapkan APK browser.
- **Gallery/Editor/Camera:** Camera diganti default; HyperOS 4 donor dapat default Gallery. `MEDIAEDITOR_APK_URL` kosong → Editor hilang. Isi input untuk ganti juga.
- **Google apps:** yang donor bawa tetap. xiaomi.eu donor punya Play Store/Services; OTA China biasanya tidak. Log list-nya di bawah `Google:`.
- **NFC:** donor NFC apps di-debloat; base marble `NQNfcNci` disalin dari base product tree. Jika base tidak punya, build warn & pertahankan donor NFC apps.
- **Runtime tweaks device:** disabled & tidak di-include, bahkan jika `extra_props=true`: thermal `sconfig=0`, `mq-deDebloat`, package disable scripts, `marble_tweaks` init service/SELinux domain di-strip dari vendor tree.
- **Apps lain yang hilang:** Print, SIM Toolkit, QR Scanner, Find Device, Downloads UI, Notes, Music, Sound Recorder, Compass, Health, TalkBack, Mi Share, Joyose, Google TV, Mi Home, Wallpaper Carousel, Mi Radio, BSGameCenter, TinyGame, donor NFC stack. Yang dipertahankan: Switch Access, Gallery, Global Calendar, Mi Account, IR app, Play Store.

## Tweaking debloat

Semua di `debloat_packages.txt`:

```
com.miui.notes                 # hapus via package name
MiuiCompass                    # atau nama folder APK
product/app/SogouIME           # atau full path
!product/priv-app/MiuiCamera   # ! = jangan pernah hapus
```

- Package yang tidak ada di ROM → skip, build tidak gagal.
- Apps penting (SystemUI, Settings, launcher, Security, GMS, WebView) dilindungi script.

## File spesifik marble

Folder `devices/marble/` berisi file yang di-copy ke ROM sebelum packing, agar sesuai hardware marble:

```
devices/marble/product/etc/device_features/   marble.xml, marblein.xml
devices/marble/product/etc/displayconfig/     display & brightness config
devices/marble/vendor/bin/hw/                 vibrator-bridge, ir-bridge, micharge-bridge
devices/marble/gpu_driver/vendor/             Adreno GPU driver + firmware + permission XMLs
devices/marble/vendor/lib64/                  libvideoservice*.so
devices/marble/product/overlay/               Radius.apk (25dp rounded corners RRO)
devices/marble/product/media/theme/default/   theme file (hapus nav bar space)
devices/marble/vendor/etc/init/               bridge rc files
devices/marble/vendor/etc/                    thermal-*.conf, 1000NitsUnlock panel XMLs
devices/marble/vendor/etc/vintf/manifest/     bridge VINTF fragments
```

File di folder ini menang atas file dari base ROM jika path sama. `devices/marble/product/overlay/` sengaja tidak dipakai untuk hardware overlays — itu datang dari base ROM & merge, bukan dari folder ini.

## Jika bootloop

Dengan `debug_adb=true`, adb start early di boot (bahkan flash dirty, karena init action override stale `/data/property` values):

```sh
adb wait-for-device logcat -b all > boot.log
adb shell dmesg > dmesg.log
grep -iE "FATAL|vintf|avc: denied|init: .*failed|hidl|aidl" boot.log
```

Jika HP terus reboot, boot ke OrangeFox, cek `/sys/fs/pstore/` untuk log boot sebelumnya.

Signature umum & artinya:

| Symptom | Penyebab | Solusi |
|---|---|---|
| `apexd: iorapd is crashing` every ~5s | iorapd butuh `/dev/iorap_dev` yang tidak ada di kernel marble | `iorapd=auto` (default) sudah set prop `false`; jika build lama, set `persist.sys.stability.PrereadEnable=false` manual |
| `com.android.phone` crash `NoClassDefFoundError: ExtTelephonyManager` | APK multiArch 64-bit-only ditolak A17 ABI check | `shared_lib_fix=auto` (default) sudah handle; build lama → tambah mapping manual |
| `Poll failed ... Function not implemented` di RenderThread / freeze di launcher | Framework butuh `epoll_pwait2`, kernel 5.10 tidak punya | Pakai Melt-Rebase kernel (`boot_img=true`) |
| Recents tidak buka, `ShellRecents: switch task by recents on 3p home` | `ro.miui.product.home` dari base brand POCO menunjuk launcher yang tidak ada di donor | Build sekarang rewrite ke launcher yang ter-install; build lama → `resetprop ro.miui.product.home com.miui.home` + kill system_server |
| `Required services extension package is missing` / `Call to getInstalledModules before metadata loaded` | Google static overlay menunjuk GMS package yang tidak ada | Build sekarang hapus overlay otomatis; build lama → hapus overlay APK + baris di `overlay/config/*.xml` |
| `avc: denied { mounton } path="/" ... tcontext=system_file` | Label root system image salah | Build sekarang handle; build lama → `adb shell chcon u:object_r:rootfs:s0 /` (temporary) |

## Struktur repo

```
.github/workflows/port-hyperos.yml   workflow utama (build)
.github/workflows/validate.yml        fast checks on push
scripts/port.sh                      seluruh proses porting
scripts/configfix.py                 normalisasi fs_config/file_contexts + root label
scripts/port_extras.sh               patch extras (overlay, RRO, idmap, PAI, dsb.)
scripts/cust_feature_resolve_fix.py  SELinux find rules untuk HyperOSCustFeatureResolve
scripts/fod_prop_cleanup.py          hapus donor FOD props
scripts/port_arch64.sh               64-bit donor fixes + 32-bit runtime overlay
scripts/port_gms.sh, port_chrome.sh, port_apps.sh   install GMS/Chrome/URL apps
scripts/framework_sigpatch.py        build-time signature bypass
scripts/jar_smali_patch.py          patch SystemServerImpl (xiaomi.eu donors)
scripts/vibrator_bridge.cpp/.sh     vendor AIDL vibrator bridge (source + build)
scripts/ir_bridge.cpp/.sh           vendor AIDL IR bridge
scripts/nits_unlock_fix.py          1000NitsUnlock panel XML verify + label
scripts/powerkeeper_fps_fix.py      PowerKeeper FPS limits (dex patch)
scripts/gpu_driver_fix.py           label Adreno GPU driver files
scripts/marble_parity_fix.py        MGLRU, swapon, TurboSched, sepolicy hash
scripts/vendor_lib_fix.py           label libvideoservice*.so
scripts/hw_codec_fix.py             HWCodecFix v1.7
tests/                                regression tests untuk semua fix di atas
tools/                                native marble tools (AC-4 OMX, BT AIDL bridge)
devices/marble/                       file spesifik marble
prebuilts/                            default apps, MIUISystemUIPlugin, bootanimation,
                                      DAX config, Lunaris Dolby, VNDK fallback, YDOS logo
debloat_packages.txt                  debloat list
LICENSE.txt                           MIT + kondisi YDOS branding
```

## Credits

- [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) & [toraidl/HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python) — porting toolkit
- Project_MINT & @jopvan1 — 64-bit porting guide
- [BaSO4X/marble_rom_build](https://github.com/BaSO4X/marble_rom_build) — native marble tools (AC-4, BT AIDL bridge) & findings GPU/VNDK/device-feature
- [sekaiacg/erofs-utils](https://github.com/sekaiacg/erofs-utils) — extract.erofs
- [Inter](https://github.com/rsms/inter) — logo HyperYDOS & version text outlines
- xiaomi.eu — marble base ROM
- @kashis_cringey_stuffs & Mebey — MIUISystemUIPlugin, Launcher, Screenshot, Security Center, Theme Manager, Package Installer, AppVault, signature bypass recipes
- bubyldian — 1000NitsUnlock v0.2
- Lunaris — Dolby Atmos app
- @Kamilek655 — reference CraftyOS build (Lunaris Dolby, vibrator bridge design)
- BlueGradientHorizon — open-source vibrator AIDL bridge
- @ModuleArchives — thermal/audio config set
- Morphe (morphe.software) — patched Gboard, YouTube, YouTube Music
- TECHMUKUL — modded global Gallery APK
- Pzqqt — Melt kernel untuk marble
- Yudharn — Melt-Rebase kernel 5.10.276
- [ssut/payload-dumper-go](https://github.com/ssut/payload-dumper-go) — unpack payload.bin
- Google/AOSP — liblp tools, e2fsdroid, apksigner/zipalign
- [Apktool](https://github.com/iBotPeaches/Apktool) & [smali/baksmali](https://github.com/google/smali) — build-time jar patching
- [REAndroid/APKEditor](https://github.com/REAndroid/APKEditor) — apktool fallback
- Magisk (topjohnwu) — magiskboot untuk unpack/repack boot images

---

Use at your own risk. Jika HP bootloop, jangan panik: selalu bisa balik via OrangeFox atau official fastboot ROM.
