#!/bin/bash
# stop.sh - Stop the touch filter and restore normal touch input

set -e

echo "=== Stopping touch filter ==="
adb shell "su -c 'killall touch_filter'" 2>/dev/null && \
    echo "Touch filter stopped. Normal touch input restored." || \
    echo "No running touch_filter process found."
