# Rooting the InkPalm 5 with a Broken Touchscreen

A chronicle of rooting a Xiaomi Moaan InkPalm 5 e-reader when the touchscreen's ghost
touches fight you at every step.

## The Goal

Root an InkPalm 5 running build `MAS_EPD105_L8AM105_V11_240307` to deploy a
touch-event filter that fixes a broken digitizer row. The device generates ~60 phantom
touch events per second at a fixed coordinate, making the screen essentially unusable.

## The Standard Guide

The established guide ([qwerty12/inkPalm-5-EPD105-root](https://github.com/qwerty12/inkPalm-5-EPD105-root))
describes two paths:

1. **Pre-patched image** — only works on build `V05_210518`. Our device runs `V11_240307`. Dead end.
2. **DIY method** — dump the kernel via recovery sideload, patch it with Magisk, flash it back.

Both paths require navigating the Android recovery menu using the touchscreen or
volume/power buttons. This is where our problems begin.

## The Ghost Touch Problem

Every step that involves the recovery menu is sabotaged by the broken digitizer.
The phantom touches instantly select "Reboot system now" before any human input
is possible. Recovery enters and exits in under a second.

What we tried and why it failed:

| Approach | Result |
|----------|--------|
| Cover the screen physically | Ghost touches are internal hardware faults, not surface touches |
| Use volume/power buttons only | Ghost touches fire before buttons can be pressed |
| `adb reboot sideload` | Not supported on this device |
| `adb reboot sideload-auto-reboot` | Not supported |
| Write `/cache/recovery/command` | Shell user (uid 2000) cannot write to `/cache` |
| Poll for sideload mode in a loop | Recovery reboots before sideload mode is ever entered |

## The Breakthrough: Platform Test Keys

Examining the device's build fingerprint revealed `test-keys` — the firmware is signed
with AOSP's publicly available test keys. This opened a critical door.

### Discovery chain

1. `adb shell getprop ro.build.display.id` → `OPM1.171019.026.20240307-161518 test-keys`
2. The FOTA updater app (`com.abupdate.fota_demo_iot`) runs as `android.uid.system` (uid 1000) with `android.permission.RECOVERY`
3. If we sign an APK with the AOSP platform test key and declare `android:sharedUserId="android.uid.system"`, it gets **system privileges**

### The system helper app

We built a minimal Android app signed with the AOSP platform test key:

- Declares `android:sharedUserId="android.uid.system"` → runs as uid 1000
- Has `android.permission.RECOVERY` and `android.permission.REBOOT`
- On launch: writes `--sideload` to `/cache/recovery/command`, then calls `PowerManager.reboot("recovery")`

When recovery boots, it reads the command file and enters sideload mode **automatically**,
completely bypassing the menu that ghost touches would sabotage.

```
adb install recovery-sideload.apk
adb shell "am start -n com.helper.recoverysideload/.MainActivity"
# Device reboots directly into sideload mode
# A polling loop catches the moment and pushes the ZIP
```

This trick was used for every recovery sideload operation throughout the process.

## Dumping the Kernel

With sideload access working, we pushed the repo's `dump_kernel_to_system_signed.zip`.
This mounts `/system` and uses `dd` to copy the boot partition to `/system/bimg.img`.

After rebooting to Android:
```
adb shell cp /system/bimg.img /sdcard/
```

## Patching the Kernel (Without the GUI)

The Magisk app's GUI is unusable with ghost touches. Instead, we extracted `magiskboot`
and the patching script directly from the Magisk APK and ran everything via ADB:

```bash
# Extract from Magisk APK
unzip Magisk-v30.7.apk -d magisk-extract
# Push binaries to device
adb push lib/armeabi-v7a/libmagiskboot.so /data/local/tmp/magisk/magiskboot
adb push assets/boot_patch.sh /data/local/tmp/magisk/
# ... (rename .so files, push all dependencies)
# Patch on device
adb shell "cd /data/local/tmp/magisk && sh boot_patch.sh /sdcard/bimg.img"
# Pull result
adb pull /data/local/tmp/magisk/new-boot.img ./magisk_patched.img
```

The "Failed to patch" messages for Samsung hex patches are normal on non-Samsung devices.

## Flashing via Fastboot

The recovery sideload method for flashing requires signing a ZIP — possible but complex.
Fastboot is simpler and the bootloader is unlocked. Ghost touches don't affect fastboot
since it's entirely hardware-button controlled.

```
adb reboot bootloader
fastboot flash boot magisk_patched.img
fastboot reboot
```

The flash succeeded. The device booted with Magisk v30.7 running.

## The su Grant Problem

Magisk was installed, but `su` requires a one-time approval via the Magisk app's popup
dialog. Ghost touches consistently hit "Deny" on this dialog.

### What didn't work for automating the grant

- **Custom recovery ZIP to write Magisk's SQLite database** — the recovery ZIP script
  ran successfully, but SELinux in the recovery environment blocked writes to `/data/adb/`
  even after `setenforce 0` (the shell context used for diagnostics was restricted;
  the update-binary context might have succeeded but couldn't be verified).
- **`pm clear com.topjohnwu.magisk`** — only clears app data, not the daemon's database
  at `/data/adb/magisk.db`.
- **Changing display density** to shift button positions — not attempted, would have
  been another option.

### What finally worked

During one brief moment when the ghost touches subsided (they can be intermittent),
the user was able to:

1. Open the Magisk app
2. Navigate to Superuser settings
3. Grant shell (com.android.shell) permanent root access

Once granted, `su` works reliably from ADB regardless of ghost touches:
```
$ adb shell "su -c 'id'"
uid=0(root) gid=0(root) groups=0(root) context=u:r:magisk:s0
```

## Key Technical Details

| Property | Value |
|----------|-------|
| Device | Xiaomi Moaan InkPalm 5 (EPD105) |
| SoC | Allwinner B300 (32-bit ARM) |
| Android | 8.1.0, security patch 2018-07-05 |
| Build | `MAS_EPD105_L8AM105_V11_240307` |
| Kernel | Linux 4.9.56, built 2024-03-07 |
| Signing | AOSP test-keys (platform + recovery) |
| Data partition | f2fs on `/dev/block/by-name/UDISK` |
| System partition | ext4 on `/dev/block/by-name/system` |
| Boot partition | `/dev/block/by-name/boot` (mmcblk0p4, 32MB) |
| Magisk | v30.7 (30700) |

## Tools Created

| File | Purpose |
|------|---------|
| `scripts/root.sh` | Orchestrates the entire rooting process |
| `scripts/build_sysapp.sh` | Builds the platform-key-signed system helper APK |
| `scripts/build_magisk_zip.sh` | Creates a signed recovery ZIP for Magisk database setup |
| `sysapp/` | Source for the system helper app |
| `recovery-zip-template/` | Template for custom recovery ZIPs |

## Lessons Learned

1. **`test-keys` is a superpower.** A device signed with AOSP test keys lets you create
   system-privileged apps with a publicly available signing key. This bypasses most
   permission barriers short of root.

2. **Recovery can be entered programmatically.** Writing `--sideload` to
   `/cache/recovery/command` before rebooting skips the recovery menu entirely.
   This is essential when the touchscreen is compromised.

3. **Magisk can be patched entirely from the command line.** The `boot_patch.sh` script
   and `magiskboot` binary from the APK work without the GUI.

4. **The recovery kernel and boot kernel are separate.** The recovery at
   `/dev/block/by-name/recovery` uses its own kernel with potentially different
   capabilities (e.g., filesystem support, SELinux policy).

5. **`signapk -w` requires Java 8.** The whole-file OTA signing tool uses internal
   Java APIs (`sun.security.pkcs.PKCS7`) removed in newer JDK versions. A portable
   JRE 8 solves this without polluting the system.
