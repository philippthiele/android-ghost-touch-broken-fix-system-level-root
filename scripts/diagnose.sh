#!/bin/bash
# diagnose.sh - Identify the touchscreen device and broken touch coordinates
#
# Run from the host PC with the device connected via USB.
# Requires: adb

set -e

echo "=== Checking ADB connection ==="
adb devices | grep -v "^$" | grep -v "List of"
echo ""

echo "=== Device Info ==="
echo "Model:  $(adb shell getprop ro.product.model | tr -d '\r')"
echo "CPU:    $(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
echo "Android:$(adb shell getprop ro.build.version.release | tr -d '\r')"
echo "Kernel: $(adb shell uname -r | tr -d '\r')"
echo ""

echo "=== Input Devices ==="
adb shell cat /proc/bus/input/devices
echo ""

echo "=== Touchscreen Capabilities ==="
# Find the touchscreen event device
TS_HANDLER=$(adb shell cat /proc/bus/input/devices | \
    grep -B5 "ABS=" | grep -i "Handlers" | head -1 | \
    grep -oE 'event[0-9]+' | head -1)

if [ -z "$TS_HANDLER" ]; then
    echo "Could not auto-detect touchscreen. Please check the device list above."
    echo "Run manually: adb shell getevent -il /dev/input/eventN"
    exit 1
fi

echo "Detected touchscreen: /dev/input/$TS_HANDLER"
echo ""
adb shell getevent -il "/dev/input/$TS_HANDLER"
echo ""

echo "=== Capturing touch events for 5 seconds ==="
echo "Do NOT touch the screen - we are looking for ghost touches."
echo ""

TMPFILE=$(mktemp)
timeout 5 adb shell getevent -t "/dev/input/$TS_HANDLER" > "$TMPFILE" 2>/dev/null || true

EVENT_COUNT=$(wc -l < "$TMPFILE")
echo "Captured $EVENT_COUNT raw events in 5 seconds."

if [ "$EVENT_COUNT" -eq 0 ]; then
    echo "No events detected. The touchscreen may not be generating ghost touches,"
    echo "or the wrong device was selected."
    rm -f "$TMPFILE"
    exit 0
fi

echo ""
echo "=== X coordinate distribution (ABS_MT_POSITION_X = 0035) ==="
grep '0003 0035' "$TMPFILE" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -10 | \
    while read count hex; do
        dec=$((16#${hex#0x}))
        printf "  %5d events at X = %d (0x%s)\n" "$count" "$dec" "$hex"
    done

echo ""
echo "=== Y coordinate distribution (ABS_MT_POSITION_Y = 0036) ==="
grep '0003 0036' "$TMPFILE" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -10 | \
    while read count hex; do
        dec=$((16#${hex#0x}))
        printf "  %5d events at Y = %d (0x%s)\n" "$count" "$dec" "$hex"
    done

echo ""
echo "=== Recommendation ==="
# Find the most common X value
TOP_X=$(grep '0003 0035' "$TMPFILE" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -1)
TOP_X_COUNT=$(echo "$TOP_X" | awk '{print $1}')
TOP_X_HEX=$(echo "$TOP_X" | awk '{print $2}')
TOP_X_DEC=$((16#${TOP_X_HEX#0x}))

TOP_Y=$(grep '0003 0036' "$TMPFILE" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -1)
TOP_Y_COUNT=$(echo "$TOP_Y" | awk '{print $1}')
TOP_Y_HEX=$(echo "$TOP_Y" | awk '{print $2}')
TOP_Y_DEC=$((16#${TOP_Y_HEX#0x}))

X_UNIQUE=$(grep '0003 0035' "$TMPFILE" | awk '{print $NF}' | sort -u | wc -l)
Y_UNIQUE=$(grep '0003 0036' "$TMPFILE" | awk '{print $NF}' | sort -u | wc -l)

echo "X has $X_UNIQUE unique values, Y has $Y_UNIQUE unique values."

if [ "$X_UNIQUE" -le "$Y_UNIQUE" ] && [ "$X_UNIQUE" -le 3 ]; then
    echo "Ghost touches cluster on X axis at ~$TOP_X_DEC."
    echo ""
    echo "Suggested command:"
    echo "  touch_filter /dev/input/$TS_HANDLER $((TOP_X_DEC - 5)) $((TOP_X_DEC + 5))"
elif [ "$Y_UNIQUE" -lt "$X_UNIQUE" ] && [ "$Y_UNIQUE" -le 3 ]; then
    echo "Ghost touches cluster on Y axis at ~$TOP_Y_DEC."
    echo ""
    echo "Suggested command:"
    echo "  touch_filter /dev/input/$TS_HANDLER $((TOP_Y_DEC - 5)) $((TOP_Y_DEC + 5)) --axis=y"
else
    echo "Ghost touches don't cluster on a single coordinate."
    echo "Most frequent X: $TOP_X_DEC ($TOP_X_COUNT events)"
    echo "Most frequent Y: $TOP_Y_DEC ($TOP_Y_COUNT events)"
    echo "You may need to widen the filter range."
fi

rm -f "$TMPFILE"
