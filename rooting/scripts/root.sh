#!/bin/bash
# root.sh - Root an InkPalm 5 e-reader via ADB
#
# This script handles the complete rooting process for devices where the
# touchscreen may be broken (ghost touches). It uses a platform-key-signed
# system app to bypass the recovery menu.
#
# Prerequisites:
#   - ADB installed and device connected
#   - Java (any version) and Android SDK build-tools (for building the helper APK)
#   - JRE 8 (downloaded automatically if not found, for OTA ZIP signing)
#   - Internet connection (to download Magisk APK, AOSP keys, JRE 8)
#
# Usage: ./rooting/scripts/root.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="/tmp/inkpalm-root"

# Paths to tools (auto-detected)
ANDROID_SDK=""
BUILD_TOOLS=""
ANDROID_JAR=""
JRE8=""

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[*]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[!]${NC} $1"; exit 1; }
step()  { echo -e "\n${GREEN}=== $1 ===${NC}"; }

########################################
# Prerequisite checks
########################################

check_prerequisites() {
    step "Checking prerequisites"

    # ADB
    command -v adb >/dev/null 2>&1 || error "adb not found. Install Android platform-tools."
    adb get-state >/dev/null 2>&1 || error "No device connected via ADB."
    info "ADB: connected ($(adb devices | grep -v List | grep device | awk '{print $1}'))"

    # Fastboot
    command -v fastboot >/dev/null 2>&1 || error "fastboot not found. Install Android platform-tools."
    info "Fastboot: found"

    # Java
    command -v javac >/dev/null 2>&1 || error "javac not found. Install a JDK."
    info "Java: $(java -version 2>&1 | head -1)"

    # Android SDK build-tools
    for sdk_path in "$ANDROID_HOME" "$ANDROID_SDK_ROOT" "$HOME/Android/Sdk"; do
        if [ -d "$sdk_path/build-tools" ]; then
            ANDROID_SDK="$sdk_path"
            BUILD_TOOLS="$(ls -d "$sdk_path/build-tools/"*/ 2>/dev/null | sort -V | tail -1)"
            break
        fi
    done
    [ -n "$BUILD_TOOLS" ] || error "Android SDK build-tools not found. Set ANDROID_HOME."
    info "Build tools: $BUILD_TOOLS"

    # Android platform JAR
    ANDROID_JAR="$(ls "$ANDROID_SDK/platforms/"*/android.jar 2>/dev/null | sort -V | tail -1)"
    [ -n "$ANDROID_JAR" ] || error "android.jar not found in SDK platforms."
    info "Android JAR: $ANDROID_JAR"

    # Device info
    local build
    build=$(adb shell getprop ro.fota.version 2>&1 | tr -d '\r')
    info "Device build: $build"

    local existing_root
    existing_root=$(adb shell "su -c 'id'" 2>&1 | tr -d '\r')
    if echo "$existing_root" | grep -q "uid=0"; then
        warn "Device is already rooted!"
        echo "$existing_root"
        exit 0
    fi
}

########################################
# Download dependencies
########################################

download_deps() {
    step "Downloading dependencies"
    mkdir -p "$WORK_DIR"

    # Magisk APK
    if [ ! -f "$WORK_DIR/Magisk.apk" ]; then
        info "Downloading latest Magisk APK..."
        gh release download -R topjohnwu/Magisk --pattern 'Magisk-*.apk' -D "$WORK_DIR" 2>/dev/null \
            || curl -sL "$(curl -s https://api.github.com/repos/topjohnwu/Magisk/releases/latest \
                | grep browser_download_url | grep 'Magisk-.*\.apk' | head -1 | cut -d'"' -f4)" \
                -o "$WORK_DIR/Magisk.apk"
        # Normalize name
        mv "$WORK_DIR"/Magisk-*.apk "$WORK_DIR/Magisk.apk" 2>/dev/null || true
    fi
    info "Magisk APK: $(ls -lh "$WORK_DIR/Magisk.apk" | awk '{print $5}')"

    # inkPalm rooting repo (for signing keys and kernel dump ZIP)
    if [ ! -d "$WORK_DIR/inkpalm-repo" ]; then
        info "Downloading inkPalm rooting repo..."
        curl -sL "https://github.com/qwerty12/inkPalm-5-EPD105-root/archive/refs/heads/main.zip" \
            -o "$WORK_DIR/repo.zip"
        unzip -qo "$WORK_DIR/repo.zip" -d "$WORK_DIR"
        mv "$WORK_DIR/inkPalm-5-EPD105-root-main" "$WORK_DIR/inkpalm-repo"
    fi
    info "Repo: kernel dump ZIP + signing keys ready"

    # AOSP platform test key (for system app signing)
    if [ ! -f "$WORK_DIR/platform.pk8" ]; then
        info "Downloading AOSP platform test keys..."
        curl -sL "https://android.googlesource.com/platform/build/+/refs/heads/main/target/product/security/platform.x509.pem?format=TEXT" \
            | base64 -d > "$WORK_DIR/platform_cert.pem"
        curl -sL "https://android.googlesource.com/platform/build/+/refs/heads/main/target/product/security/platform.pk8?format=TEXT" \
            | base64 -d > "$WORK_DIR/platform.pk8"
    fi
    info "Platform keys: ready"

    # JRE 8 (for signapk -w)
    if [ ! -f "$WORK_DIR/jre8/bin/java" ]; then
        info "Downloading portable JRE 8 (needed for OTA signing)..."
        curl -sL "https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u432-b06/OpenJDK8U-jre_x64_linux_hotspot_8u432b06.tar.gz" \
            -o "$WORK_DIR/jre8.tar.gz"
        mkdir -p "$WORK_DIR/jre8"
        tar xzf "$WORK_DIR/jre8.tar.gz" -C "$WORK_DIR/jre8" --strip-components=1
    fi
    JRE8="$WORK_DIR/jre8/bin/java"
    info "JRE 8: ready"
}

########################################
# Build the system helper app
########################################

build_sysapp() {
    step "Building system helper app (platform-key-signed)"

    local app_dir="$WORK_DIR/sysapp"
    mkdir -p "$app_dir/build/classes" "$app_dir/build/apk"

    # Copy sources from repo
    cp -r "$ROOT_DIR/sysapp/AndroidManifest.xml" "$app_dir/"
    mkdir -p "$app_dir/src/com/helper/recoverysideload"
    cp "$ROOT_DIR/sysapp/src/com/helper/recoverysideload/MainActivity.java" \
       "$app_dir/src/com/helper/recoverysideload/"

    # Compile
    javac -source 1.8 -target 1.8 -classpath "$ANDROID_JAR" \
        -d "$app_dir/build/classes" \
        "$app_dir/src/com/helper/recoverysideload/MainActivity.java" 2>&1 | grep -v "^warning" || true

    # DEX
    "${BUILD_TOOLS}d8" --min-api 27 --output "$app_dir/build/apk" \
        "$app_dir/build/classes/com/helper/recoverysideload/MainActivity.class"

    # Package
    "${BUILD_TOOLS}aapt" package -f -M "$app_dir/AndroidManifest.xml" \
        -I "$ANDROID_JAR" -F "$app_dir/build/app-unsigned.apk" "$app_dir/build/apk/"

    # Align + Sign with platform key
    "${BUILD_TOOLS}zipalign" -f 4 "$app_dir/build/app-unsigned.apk" "$app_dir/build/app-aligned.apk"
    "${BUILD_TOOLS}apksigner" sign \
        --key "$WORK_DIR/platform.pk8" --cert "$WORK_DIR/platform_cert.pem" \
        --out "$WORK_DIR/recovery-sideload.apk" "$app_dir/build/app-aligned.apk" 2>&1 | grep -v WARNING || true

    info "System helper APK built: $WORK_DIR/recovery-sideload.apk"
}

########################################
# Sideload helper: reboot to sideload and push a ZIP
########################################

sideload_zip() {
    local zip_file="$1"
    local description="$2"

    info "Sideloading: $description"

    # Push ZIP and launch helper app
    adb push "$zip_file" /sdcard/update.zip >/dev/null 2>&1
    adb shell "am start -n com.helper.recoverysideload/.MainActivity" >/dev/null 2>&1

    # Poll for sideload mode and push
    info "Waiting for sideload mode (this takes ~20 seconds)..."
    sleep 5
    local attempts=0
    while [ $attempts -lt 120 ]; do
        local result
        result=$(adb sideload "$zip_file" 2>&1) || true
        if echo "$result" | grep -qi "Total xfer"; then
            info "Sideload complete!"
            return 0
        fi
        attempts=$((attempts + 1))
        sleep 0.5
    done

    error "Sideload timed out after 60 seconds. Is the helper app installed?"
}

########################################
# Wait for device to boot into Android
########################################

wait_for_device() {
    info "Waiting for device to boot..."
    adb wait-for-device
    sleep 15
    adb get-state >/dev/null 2>&1
    info "Device is back online."
}

########################################
# Phase 1: Dump the kernel
########################################

phase_dump_kernel() {
    step "Phase 1: Dump kernel from device"

    # Install the helper app
    info "Installing system helper app..."
    adb install "$WORK_DIR/recovery-sideload.apk" >/dev/null 2>&1
    info "Helper app installed (runs as system uid with RECOVERY permission)"

    # Sideload the kernel dump ZIP
    sideload_zip "$WORK_DIR/inkpalm-repo/dump_kernel_to_system_signed.zip" \
        "kernel dump (writes boot partition to /system/bimg.img)"

    wait_for_device

    # Copy kernel image
    adb shell "cp /system/bimg.img /sdcard/" 2>&1
    info "Kernel image copied to /sdcard/bimg.img"
}

########################################
# Phase 2: Patch kernel with Magisk
########################################

phase_patch_kernel() {
    step "Phase 2: Patch kernel with Magisk (command-line, no GUI)"

    # Install Magisk APK (needed for daemon later)
    info "Installing Magisk APK..."
    adb install "$WORK_DIR/Magisk.apk" >/dev/null 2>&1

    # Extract Magisk tools
    local magisk_extract="$WORK_DIR/magisk-extract"
    if [ ! -d "$magisk_extract" ]; then
        unzip -qo "$WORK_DIR/Magisk.apk" -d "$magisk_extract"
    fi

    # Push patching tools to device
    info "Pushing Magisk patching tools to device..."
    adb shell "mkdir -p /data/local/tmp/magisk" 2>/dev/null
    local assets=("boot_patch.sh" "util_functions.sh" "stub.apk")
    for f in "${assets[@]}"; do
        adb push "$magisk_extract/assets/$f" /data/local/tmp/magisk/ >/dev/null 2>&1
    done
    adb push "$magisk_extract/assets/chromeos" /data/local/tmp/magisk/chromeos/ >/dev/null 2>&1

    # Push and rename native libs
    local libs=("libmagiskboot.so:magiskboot" "libmagiskinit.so:magiskinit"
                "libmagisk.so:magisk" "libinit-ld.so:init-ld"
                "libbusybox.so:busybox" "libmagiskpolicy.so:magiskpolicy")
    for entry in "${libs[@]}"; do
        local src="${entry%%:*}"
        local dst="${entry##*:}"
        adb push "$magisk_extract/lib/armeabi-v7a/$src" "/data/local/tmp/magisk/$dst" >/dev/null 2>&1
    done
    adb shell "chmod 755 /data/local/tmp/magisk/magiskboot /data/local/tmp/magisk/magiskinit \
        /data/local/tmp/magisk/magisk /data/local/tmp/magisk/init-ld \
        /data/local/tmp/magisk/busybox /data/local/tmp/magisk/magiskpolicy \
        /data/local/tmp/magisk/boot_patch.sh"

    # Patch the kernel
    info "Patching boot image with Magisk..."
    adb shell "cd /data/local/tmp/magisk && KEEPVERITY=true KEEPFORCEENCRYPT=true \
        PATCHVBMETAFLAG=false RECOVERYMODE=false BOOTMODE=true \
        sh boot_patch.sh /sdcard/bimg.img" 2>&1 | while read -r line; do
        echo "  $line"
    done

    # Pull patched image
    adb pull /data/local/tmp/magisk/new-boot.img "$WORK_DIR/magisk_patched.img" >/dev/null 2>&1
    info "Patched boot image: $WORK_DIR/magisk_patched.img ($(ls -lh "$WORK_DIR/magisk_patched.img" | awk '{print $5}'))"
}

########################################
# Phase 3: Flash via fastboot
########################################

phase_flash() {
    step "Phase 3: Flash patched kernel via fastboot"

    warn "THIS IS THE POINT OF NO RETURN."
    warn "No stock firmware exists for this device."
    echo ""
    read -rp "Flash the Magisk-patched boot image? [y/N] " confirm
    [ "$confirm" = "y" ] || [ "$confirm" = "Y" ] || error "Aborted by user."

    info "Rebooting to fastboot..."
    adb reboot bootloader
    sleep 10

    fastboot devices | grep -q "." || error "Device not found in fastboot mode."
    info "Device in fastboot mode."

    info "Flashing boot partition..."
    fastboot flash boot "$WORK_DIR/magisk_patched.img" 2>&1 | while read -r line; do
        echo "  $line"
    done

    info "Rebooting..."
    fastboot reboot
    wait_for_device
}

########################################
# Phase 4: Verify and grant root
########################################

phase_verify() {
    step "Phase 4: Verify Magisk and grant root"

    local version
    version=$(adb shell "/sbin/magisk -c" 2>&1 | tr -d '\r')
    if echo "$version" | grep -q "MAGISK"; then
        info "Magisk is running: $version"
    else
        error "Magisk does not appear to be running. Check device boot."
    fi

    # Test su
    local su_result
    su_result=$(timeout 5 adb shell "su -c 'id'" 2>&1 | tr -d '\r') || true

    if echo "$su_result" | grep -q "uid=0"; then
        info "Root access confirmed: $su_result"
    else
        warn "su returned: $su_result"
        echo ""
        echo "Magisk is installed but shell root access needs to be granted."
        echo ""
        echo "You need to open the Magisk app on the device and grant root to"
        echo "'Shell' (com.android.shell) in the Superuser tab."
        echo ""
        echo "If ghost touches make this difficult, keep trying — the touches"
        echo "can be intermittent. You only need to do this once."
        echo ""
        read -rp "Press Enter once you have granted shell root access..." _
        su_result=$(timeout 5 adb shell "su -c 'id'" 2>&1 | tr -d '\r') || true
        if echo "$su_result" | grep -q "uid=0"; then
            info "Root access confirmed: $su_result"
        else
            warn "Root access not yet working. You can retry later with:"
            warn "  adb shell \"su -c 'id'\""
            warn "Grant shell access in Magisk's Superuser tab first."
        fi
    fi
}

########################################
# Cleanup
########################################

cleanup() {
    step "Cleanup"
    adb shell "su -c 'rm -f /system/bimg.img'" 2>/dev/null || true
    adb shell "rm -rf /data/local/tmp/magisk" 2>/dev/null || true
    info "Temporary files removed from device."
    info "Working files preserved in $WORK_DIR"
}

########################################
# Main
########################################

main() {
    echo ""
    echo "============================================"
    echo "  InkPalm 5 Rooting Script"
    echo "  (with ghost-touch workarounds)"
    echo "============================================"
    echo ""

    check_prerequisites
    download_deps
    build_sysapp
    phase_dump_kernel
    phase_patch_kernel
    phase_flash
    phase_verify
    cleanup

    step "Done"
    info "Your InkPalm 5 is rooted with Magisk."
    info "You can now deploy the touch filter with: ./scripts/deploy.sh"
}

main "$@"
