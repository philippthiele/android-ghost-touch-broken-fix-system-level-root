# Android Touch Row Broken Fix

System-level touch event filter for Android devices with a broken row of touch pixels.

Grabs the real touchscreen exclusively at the Linux input level, filters out ghost touches
in a specified coordinate range, and forwards everything else through a virtual input device.
This prevents the ghost touches from ever reaching Android's input system, unlike app-level
overlay blockers.

## The Problem

Some touchscreen devices develop a broken row (or column) of pixels in the touch digitizer
that constantly generates false touch events. On the Xiaomi Moaan InkPalm 5, for example,
this manifests as ~60 ghost touch events per second at a fixed X coordinate. This overwhelms
Android's input system and makes the entire touchscreen unresponsive.

## How It Works

1. **EVIOCGRAB** - Exclusively grabs the real touchscreen device so no events reach Android
2. **uinput** - Creates a virtual touchscreen that mirrors all capabilities of the real one
3. **Filter** - Reads touch frames, drops contacts in the broken coordinate range, forwards the rest

## Prerequisites

- **Rooted Android device** - Required for EVIOCGRAB and /dev/uinput access
  - For InkPalm 5: see [rooting/](rooting/) for an automated script, or the original [inkPalm-5-EPD105-root](https://github.com/qwerty12/inkPalm-5-EPD105-root) guide
- **ADB** - For deployment and diagnostics
- **ARM cross-compiler** - For building the binary

Install the cross-compiler on Ubuntu/Debian:
```bash
sudo apt install gcc-arm-linux-gnueabihf
```

## Quick Start

### 1. Diagnose

Identify the touchscreen device and broken coordinate range:
```bash
./scripts/diagnose.sh
```

This will capture ghost touch events and recommend filter parameters.

### 2. Build

```bash
make
```

### 3. Deploy

```bash
./scripts/deploy.sh /dev/input/event0 608 618
```

Where `608 618` is the coordinate range to block (use values from diagnose).

### 4. Stop

```bash
./scripts/stop.sh
```

This kills the filter and restores normal touchscreen operation.

## Usage

```
touch_filter <event_device> <coord_min> <coord_max> [options]

Arguments:
  event_device  Path to input device (e.g., /dev/input/event0)
  coord_min     Lower bound of blocked range (inclusive)
  coord_max     Upper bound of blocked range (inclusive)

Options:
  --axis=x      Filter on X axis (default)
  --axis=y      Filter on Y axis
  --margin=N    Add N pixels of margin on each side (default: 0)
```

### InkPalm 5 Example

The InkPalm 5's touchscreen (`goodix-ts`) reports coordinates with X and Y axes swapped
relative to the display. A horizontal broken row on screen appears as a fixed X value
in raw touch coordinates. Our device showed ghost touches at X=613:

```bash
./scripts/deploy.sh /dev/input/event0 608 618
```

## Persistence Across Reboots

The deploy script automatically installs an Android init service at
`/system/etc/init/touch_filter.rc` so the filter starts on every boot.

The init service sets SELinux to permissive (required for EVIOCGRAB and
`/dev/uinput` access) and launches the filter with a short delay to ensure
input devices are ready.

To set it up manually:
```bash
adb shell "su -c 'mount -o rw,remount /system'"
adb shell "su -c 'cat > /system/etc/init/touch_filter.rc << EOF
service touch_filter /system/bin/sh -c \"sleep 5 && setenforce 0 && exec /data/local/tmp/touch_filter /dev/input/event0 608 618\"
    class late_start
    user root
    group root input
    oneshot
    seclabel u:r:magisk:s0
EOF
'"
adb shell "su -c 'chmod 644 /system/etc/init/touch_filter.rc'"
adb shell "su -c 'mount -o ro,remount /system'"
```

To remove auto-start:
```bash
adb shell "su -c 'mount -o rw,remount /system && rm /system/etc/init/touch_filter.rc && mount -o ro,remount /system'"
```

## Troubleshooting

### SELinux blocks access
The deploy script handles this automatically by setting SELinux to permissive.
To do it manually: `adb shell "su -c 'setenforce 0'"`

### Wrong input device
Run `adb shell cat /proc/bus/input/devices` to list all input devices.
Look for one with "touch" in the name and ABS capabilities.

### Touch stops working entirely
Run `./scripts/stop.sh` or `adb shell "su -c 'killall touch_filter'"`.
If the process crashes, EVIOCGRAB is automatically released by the kernel.

### Filter range too narrow / too wide
Use `./scripts/diagnose.sh` to re-analyze the ghost touch coordinates,
or adjust the range manually. A wider range blocks more area but may
filter out legitimate touches near the broken row.
