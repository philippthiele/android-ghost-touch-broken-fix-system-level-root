# Rooting the InkPalm 5

Scripts and tools to root the Xiaomi Moaan InkPalm 5 e-reader, designed to work
even when the touchscreen is broken (ghost touches).

This builds on the excellent [inkPalm-5-EPD105-root](https://github.com/qwerty12/inkPalm-5-EPD105-root)
guide by qwerty12, adding automation and workarounds for broken digitizers.

## How It Works

The InkPalm 5's firmware is signed with AOSP test keys. This lets us build a
system-privileged app that can reboot directly into recovery sideload mode,
bypassing the recovery menu entirely. Ghost touches cannot interfere because
the menu is never shown.

The process:

1. **Install a helper app** signed with the AOSP platform test key. It runs as
   `android.uid.system` and has the `RECOVERY` permission.
2. **Dump the kernel** by sideloading a recovery ZIP that copies the boot
   partition to `/system/bimg.img`.
3. **Patch the kernel** with Magisk using `magiskboot` from the command line
   (no GUI needed).
4. **Flash the patched kernel** via fastboot (no touchscreen interaction required).
5. **Grant root access** in the Magisk app (one-time manual step).

## Prerequisites

- **Linux PC** with the following installed:
  - `adb` and `fastboot` (Android platform-tools)
  - JDK (any version, for compiling the helper app)
  - Android SDK with build-tools and a platform JAR
  - `curl`, `unzip`, `zip`
- **InkPalm 5** connected via USB with ADB debugging enabled
- **Internet connection** (to download Magisk, AOSP keys, JRE 8)

Install platform-tools on Ubuntu/Debian:
```bash
sudo apt install adb fastboot
```

## Quick Start

```bash
./rooting/scripts/root.sh
```

The script is interactive and will:
1. Check all prerequisites
2. Download Magisk, signing keys, and a portable JRE 8
3. Build the system helper app
4. Dump and patch the kernel
5. Ask for confirmation before flashing
6. Verify root access

**The only manual step** is granting shell root access in the Magisk app after
flashing. The script will pause and wait for you to do this.

## Manual Step: Granting Root

After flashing, Magisk is installed but needs to grant root to the ADB shell:

1. Open the **Magisk** app on the device
2. Go to the **Superuser** tab
3. Find **Shell** (com.android.shell) and toggle it to **Allow**

If ghost touches make this difficult, keep trying. The touches can be intermittent
and you only need to succeed once. Once granted, root persists across reboots.

Verify with:
```bash
adb shell "su -c 'id'"
# Expected: uid=0(root) gid=0(root) ...
```

## Warnings

- **No stock firmware exists.** If something goes wrong during flashing, there is
  no official recovery image. The script asks for confirmation before flashing.
- **OTA updates may break** after rooting, especially since the kernel dump step
  writes to `/system`.
- **This has been tested on one device.** Your mileage may vary.

## What's in This Directory

```
rooting/
  README.md              This file
  JOURNEY.md             Detailed story of the rooting process and discoveries
  scripts/
    root.sh              Main rooting script (run this)
  sysapp/                Source for the system helper app
    AndroidManifest.xml
    src/com/helper/recoverysideload/
      MainActivity.java
```

## Tested Configuration

| Property | Value |
|----------|-------|
| Device | InkPalm 5 (EPD105) |
| Build | MAS_EPD105_L8AM105_V11_240307 |
| Android | 8.1.0 |
| Kernel | 4.9.56 |
| Magisk | v30.7 |

## Credits

- [qwerty12](https://github.com/qwerty12/inkPalm-5-EPD105-root) for the original
  rooting guide, kernel dump ZIP, and recovery signing keys
- [topjohnwu](https://github.com/topjohnwu/Magisk) for Magisk
