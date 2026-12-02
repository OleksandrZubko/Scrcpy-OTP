#!/usr/bin/env zsh
set -euo pipefail

DIR="${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

echo "=== scrcpy-otp installer (macOS) ==="

# 1. Check required tools
missing=()
command -v python3 >/dev/null 2>&1 || missing+=("python3")
command -v swiftc  >/dev/null 2>&1 || missing+=("swiftc (Xcode Command Line Tools: xcode-select --install)")
command -v adb     >/dev/null 2>&1 || missing+=("adb (brew install --cask android-platform-tools)")
command -v scrcpy  >/dev/null 2>&1 || missing+=("scrcpy (brew install scrcpy)")

if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Missing prerequisites:"
    for m in "${missing[@]}"; do
        echo "  - $m"
    done
    exit 1
fi

# 2. Compile native macOS floating HUD
echo "1/3 Compiling otp_hud..."
swiftc -O "$DIR/otp_hud.swift" -o "$DIR/otp_hud"
chmod +x "$DIR/fetch_and_paste_otp.py" "$DIR/scrcpy-otp.sh" "$DIR/otp_hud"

# 3. Install symlink into PATH
BIN_DIR="/opt/homebrew/bin"
[[ ! -d "$BIN_DIR" ]] && BIN_DIR="/usr/local/bin"
echo "2/3 Installing symlink -> $BIN_DIR/scrcpy-otp"
ln -sf "$DIR/scrcpy-otp.sh" "$BIN_DIR/scrcpy-otp"

# 4. Initialize empty local config if none exists (chmod 600)
CFG="$HOME/.scrcpy_otp.json"
if [[ ! -f "$CFG" ]]; then
    echo "3/3 Creating initial config at $CFG (chmod 600)..."
    cat > "$CFG" << 'EOF'
{
  "active": "auto",
  "sender_filter": "noreply@gifted.fyi",
  "subject_prefix": "Gifted Security Code:",
  "accounts": {}
}
EOF
    chmod 600 "$CFG"
    echo "    Open the ⚙ icon on the floating button to add your IMAP mailbox(es)."
else
    echo "3/3 Keeping existing config at $CFG."
fi

echo ""
echo "Done! Run 'scrcpy-otp' in Terminal to launch."
