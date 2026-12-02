#!/usr/bin/env zsh
set -euo pipefail

DIR="${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

usage() {
    cat << 'EOF'
Usage: scrcpy-otp [options] [device_serial]

Options:
  --wifi          Switch USB physical device to Wi-Fi ADB (tcpip 5555) and connect
  --usb           Prefer USB over Wi-Fi when both are connected for the same device
  --scrcpy        Force scrcpy window even for Android Emulator (useful for -no-window)
  --hud-only      Launch only the floating ⚡ OTP button (attach to Emulator or standalone)
  -h, --help      Show this help

Examples:
  scrcpy-otp                        # Auto-detect physical device or emulator
  scrcpy-otp --wifi                 # Enable Wi-Fi ADB on USB phone and launch
  scrcpy-otp emulator-5554          # Attach ⚡ OTP directly to Android Emulator
  scrcpy-otp 192.168.0.103:5555     # Launch for specific Wi-Fi device
EOF
}

PREFER_USB=0
ENABLE_WIFI=0
FORCE_SCRCPY=0
HUD_ONLY=0
SERIAL=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --wifi) ENABLE_WIFI=1 ;;
        --usb) PREFER_USB=1 ;;
        --scrcpy) FORCE_SCRCPY=1 ;;
        --hud-only) HUD_ONLY=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "Unknown option: $1" >&2; usage; exit 1 ;;
        *) SERIAL="$1" ;;
    esac
    shift
done

# Optional: switch USB phone to Wi-Fi ADB automatically
if [[ $ENABLE_WIFI -eq 1 ]]; then
    USB_SER="$(adb devices | awk 'NR>1 && $2=="device" && $1 !~ /^emulator-/ && $1 !~ /:/ {print $1; exit}')"
    if [[ -z "$USB_SER" ]]; then
        echo "No USB physical device found to enable Wi-Fi ADB." >&2
        exit 1
    fi
    echo "Enabling Wi-Fi ADB on $USB_SER (port 5555)..."
    adb -s "$USB_SER" tcpip 5555 >/dev/null
    sleep 2
    PHONE_IP="$(adb -s "$USB_SER" shell ip -f inet addr show wlan0 | awk '/inet / {print $2}' | cut -d/ -f1 | tr -d '\r')"
    if [[ -z "$PHONE_IP" ]]; then
        echo "Could not detect Wi-Fi IP (wlan0) on $USB_SER." >&2
        exit 1
    fi
    adb connect "${PHONE_IP}:5555"
    SERIAL="${PHONE_IP}:5555"
fi

# Collect connected ADB devices
if [[ -z "$SERIAL" ]]; then
    typeset -a ALL_LINES
    ALL_LINES=("${(@f)$(adb devices -l | awk 'NR>1 && $2=="device" {print}')}")

    if [[ ${#ALL_LINES[@]} -eq 0 || -z "${ALL_LINES[1]}" ]]; then
        echo "No connected Android devices or emulators found (check 'adb devices')." >&2
        exit 1
    fi

    # Deduplicate same physical device connected over both USB and Wi-Fi
    typeset -A MODEL_WIFI MODEL_USB
    typeset -a CANDIDATES LABELS

    for line in "${ALL_LINES[@]}"; do
        ser="${line%% *}"
        model="$(echo "$line" | sed -n 's/.*model:\([^ ]*\).*/\1/p')"
        [[ -z "$model" ]] && model="Android"
        if [[ "$ser" == *:* ]]; then
            MODEL_WIFI[$model]="$ser"
        elif [[ "$ser" != emulator-* ]]; then
            MODEL_USB[$model]="$ser"
        fi
    done

    typeset -A SEEN_MODELS
    for line in "${ALL_LINES[@]}"; do
        ser="${line%% *}"
        model="$(echo "$line" | sed -n 's/.*model:\([^ ]*\).*/\1/p')"
        [[ -z "$model" ]] && model="Android"

        if [[ "$ser" == emulator-* ]]; then
            CANDIDATES+=("$ser")
            LABELS+=("Emulator: $ser ($model)")
        else
            [[ -n "${SEEN_MODELS[$model]:-}" ]] && continue
            SEEN_MODELS[$model]=1
            if [[ $PREFER_USB -eq 1 && -n "${MODEL_USB[$model]:-}" ]]; then
                CANDIDATES+=("${MODEL_USB[$model]}")
                LABELS+=("Physical USB: $model (${MODEL_USB[$model]})")
            elif [[ -n "${MODEL_WIFI[$model]:-}" ]]; then
                CANDIDATES+=("${MODEL_WIFI[$model]}")
                LABELS+=("Physical Wi-Fi: $model (${MODEL_WIFI[$model]})")
            else
                CANDIDATES+=("$ser")
                LABELS+=("Physical USB: $model ($ser)")
            fi
        fi
    done

    if [[ ${#CANDIDATES[@]} -eq 1 ]]; then
        SERIAL="${CANDIDATES[1]}"
        echo "Selected: ${LABELS[1]}"
    else
        echo "Multiple Android targets detected:"
        for idx in {1..${#CANDIDATES[@]}}; do
            echo "  $idx) ${LABELS[$idx]}"
        done
        printf "Choose target [1-%d]: " "${#CANDIDATES[@]}"
        read -r choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#CANDIDATES[@]} )); then
            SERIAL="${CANDIDATES[$choice]}"
        else
            SERIAL="${CANDIDATES[1]}"
        fi
    fi
fi

# Ensure otp_hud binary is compiled
if [[ ! -x "$DIR/otp_hud" ]]; then
    echo "Compiling otp_hud..."
    swiftc -O "$DIR/otp_hud.swift" -o "$DIR/otp_hud"
fi

# Launch mode: Emulator (dock directly to Emulator window) vs Physical device (scrcpy + docked HUD)
if [[ "$SERIAL" == emulator-* && $FORCE_SCRCPY -eq 0 ]] || [[ $HUD_ONLY -eq 1 ]]; then
    EMU_PID="$(pgrep -f "qemu-system-" | head -n 1 || true)"
    if [[ -n "$EMU_PID" ]]; then
        echo "Attaching ⚡ OTP button to Android Emulator (PID=$EMU_PID, serial=$SERIAL)..."
        exec "$DIR/otp_hud" --script "$DIR/fetch_and_paste_otp.py" --serial "$SERIAL" --watch-pid "$EMU_PID"
    else
        echo "Emulator window PID not found — launching standalone ⚡ OTP for $SERIAL..."
        exec "$DIR/otp_hud" --script "$DIR/fetch_and_paste_otp.py" --serial "$SERIAL"
    fi
else
    echo "Launching scrcpy + ⚡ OTP for $SERIAL..."
    scrcpy -s "$SERIAL" --max-size 1280 --max-fps 30 --video-bit-rate 4M --no-audio --stay-awake --window-title "Android ($SERIAL)" > /tmp/scrcpy_otp.log 2>&1 &
    SCRCPY_PID=$!

    "$DIR/otp_hud" --script "$DIR/fetch_and_paste_otp.py" --serial "$SERIAL" --watch-pid "$SCRCPY_PID" &
    HUD_PID=$!

    trap 'kill "$HUD_PID" "$SCRCPY_PID" 2>/dev/null || true' INT TERM EXIT
    wait "$SCRCPY_PID" || true
    kill "$HUD_PID" 2>/dev/null || true
fi
