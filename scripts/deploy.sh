#!/bin/bash
# deploy.sh - Deploy and run the touch filter on the device
#
# Usage: ./scripts/deploy.sh <event_device> <coord_min> <coord_max> [options...]
# Example: ./scripts/deploy.sh /dev/input/event0 608 618

set -e

if [ $# -lt 3 ]; then
    echo "Usage: $0 <event_device> <coord_min> <coord_max> [--axis=x|y] [--margin=N]"
    echo ""
    echo "Example (InkPalm 5 with broken row at X=613):"
    echo "  $0 /dev/input/event0 608 618"
    exit 1
fi

EVENT_DEV="$1"
COORD_MIN="$2"
COORD_MAX="$3"
shift 3
EXTRA_ARGS="$*"

BINARY="touch_filter"
DEVICE_PATH="/data/local/tmp/touch_filter"

# Check binary exists
if [ ! -f "$BINARY" ]; then
    echo "Error: $BINARY not found. Run 'make' first."
    exit 1
fi

# Check ADB connection
echo "=== Checking ADB connection ==="
adb get-state > /dev/null 2>&1 || { echo "Error: no device connected"; exit 1; }

# Check for root
echo "=== Checking root access ==="
ROOT_CHECK=$(adb shell "su -c 'id'" 2>&1 | tr -d '\r')
if ! echo "$ROOT_CHECK" | grep -q "uid=0"; then
    echo "Error: root access required. Got: $ROOT_CHECK"
    echo "Please root your device first."
    exit 1
fi
echo "Root access confirmed."

# Stop any existing instance
echo "=== Stopping any existing filter ==="
adb shell "su -c 'killall touch_filter'" 2>/dev/null || true
sleep 1

# Push binary
echo "=== Pushing binary to device ==="
adb push "$BINARY" "$DEVICE_PATH"
adb shell "chmod 755 $DEVICE_PATH"

# Handle SELinux
echo "=== Checking SELinux ==="
SELINUX=$(adb shell "su -c 'getenforce'" 2>&1 | tr -d '\r')
if [ "$SELINUX" = "Enforcing" ]; then
    echo "SELinux is Enforcing. Setting to Permissive for touch_filter access."
    adb shell "su -c 'setenforce 0'"
    echo "SELinux set to Permissive."
fi

# Run the filter
echo "=== Starting touch filter ==="
echo "Device: $EVENT_DEV"
echo "Range: [$COORD_MIN, $COORD_MAX]"
echo "Extra args: $EXTRA_ARGS"
echo ""

adb shell "su -c 'nohup $DEVICE_PATH $EVENT_DEV $COORD_MIN $COORD_MAX $EXTRA_ARGS > /data/local/tmp/touch_filter.log 2>&1 &'"

sleep 2

# Verify it's running
PID=$(adb shell "su -c 'pidof touch_filter'" 2>/dev/null | tr -d '\r')
if [ -n "$PID" ]; then
    echo "Touch filter running (PID: $PID)"
    echo ""
    echo "=== Filter log ==="
    adb shell "cat /data/local/tmp/touch_filter.log"
else
    echo "Error: touch_filter does not appear to be running."
    echo "Check logs:"
    adb shell "cat /data/local/tmp/touch_filter.log"
    exit 1
fi

# Install init service for auto-start on boot
echo ""
echo "=== Installing boot service ==="
adb shell "su -c 'mount -o rw,remount /system'"
adb shell "su -c 'cat > /system/etc/init/touch_filter.rc << EOF
service touch_filter /system/bin/sh -c \"sleep 5 && setenforce 0 && exec $DEVICE_PATH $EVENT_DEV $COORD_MIN $COORD_MAX $EXTRA_ARGS\"
    class late_start
    user root
    group root input
    oneshot
    seclabel u:r:magisk:s0
EOF
'"
adb shell "su -c 'chmod 644 /system/etc/init/touch_filter.rc'"
adb shell "su -c 'mount -o ro,remount /system'"
echo "Boot service installed. Filter will auto-start on reboot."
echo ""
echo "To stop: ./scripts/stop.sh"
echo "To view logs: adb shell cat /data/local/tmp/touch_filter.log"
