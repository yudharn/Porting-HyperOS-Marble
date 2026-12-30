# Native marble tools

Copied from the upstream marble port project at commit `3c04685`; see the
main README Credits for attribution.

The upstream repository does not ship a LICENSE file. The code is kept here
for personal use; redistributing it needs the original author's permission.

| Directory | What it does | Build requirements |
|---|---|---|
| `bluetooth_audio_aidl_bridge/` | Exposes the Android Bluetooth Audio AIDL V3 service on top of the legacy HIDL 2.0 software / 2.1 offload backends (FMQ PCM translation, A2DP/hearing aid, LHDC v5 companion, stale-port audio HAL isolation, audio policy patch). | Android NDK r27d, AOSP VNDK 32 prebuilts, donor Bluetooth JNI from the port ROM, Rust for the LHDC companion. Read its `README.md` before building. |
| `ac4_compat/` | Keeps the marble vendor Dolby AC-4 OMX decoder usable on Android 15+ by renaming the verified decoder and building a small OMX wrapper. `profiles.json` binds the decoder and wrapper hashes, so the wrapper must be built with NDK r27d on an x86_64 host. | Android NDK r27d, the extracted donor vendor tree, `python3`. Run `python3 -m unittest tools.ac4_compat.test_apply` for the host-side tests. |

`vendor_sepolicy.py` is the shared CIL helper used by the Bluetooth
bridge installation.

## What this port already uses

The shell-level findings from the same repository are integrated in the port:

- `scripts/gpu_stability_fix.py`: the Vulkan `hwservicemanager_prop` CIL rule
  is always applied during the build when the policy declares the types (with
  the stale precompiled policy removed). With `GPU_STABILITY=true`, KGSL
  preemption is also disabled in the vendor post-boot script. `--no-kgsl`
  skips only the KGSL patch. `DISPLAY_FRAME_UNLOCK=true` writes the 120 Hz
  frame-limit props; both toggles are off by default.
- `VNDK_FALLBACK_DIR` (`prebuilts/vndk`): a prebuilt
  `com.android.vndk.v32.apex` is used when the base ROM does not ship the VNDK
  version the marble vendor links against.
- `persist.sys.adoptable=force_off` and the safe marble `device_features`
  entries (display, game, eyecare); identity/branding and network-hiding
  entries from the upstream file are deliberately not copied.
- `scripts/fod_prop_cleanup.py`: the donor FOD flags, coordinates and target
  area are removed from the ported donor build.props so marble's stock vendor
  fingerprint settings win.
- `scripts/overlay_resource_patch.py` + `patch_base_overlays`: the merged
  `MiuiFrameworkResOverlay.apk` gets the HyperOS 4 eye-care version (4), and
  `AospFrameworkResOverlay.apk` points its credential provider at
  `com.miui.passwords` when that package is installed.

`bluetooth_audio_fix` and `ac4_compat_fix` run automatically when the
toolchain is available (`NATIVE_MARBLE_TOOLS=auto`): the port workflow installs
NDK r27d, the Rust Android target and 7z, then `port.sh` builds and installs
both. `NATIVE_MARBLE_TOOLS=true` requires the toolchain, `false` skips them.
The vibrator alias proxy is intentionally not included: the port already ships
its own `vibrator-bridge` and the two would fight over `IVibrator/default`.
