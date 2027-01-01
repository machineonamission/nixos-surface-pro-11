#!/usr/bin/env bash
# Install the SP11 touch keyboard (Plasma Keyboard + Surface-Flex-style layout, emoji, mic).
# User-level only: NO sudo. Idempotent; re-running also re-enables it after an auto-fallback.
#   scripts/install-sp11-keyboard.sh              install / update
#   scripts/install-sp11-keyboard.sh --uninstall  back to the stock Plasma Keyboard
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO/keyboard"
STOCK=/usr/share/plasma/keyboard/layouts
STOCK_DESKTOP=/usr/share/applications/org.kde.plasma.keyboard.desktop
DEST="$HOME/.local/share/sp11-keyboard/layouts"
APPS="$HOME/.local/share/applications"
BIN="$HOME/.local/bin"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/sp11-keyboard"
KB_DESKTOP="$APPS/org.kde.plasma.keyboard.sp11.desktop"
TS="$(date +%Y-%m-%d_%H-%M-%S)"
BK="$REPO/.backups/${TS}_sp11-keyboard"

reload() {
  qdbus6 org.kde.KWin /KWin reconfigure 2>/dev/null || true
  # never kill plasma-keyboard (KWin won't respawn it until next login); the wrapper
  # restarts its child in place on SIGUSR1
  pkill -USR1 -x -f "bash $BIN/sp11-plasma-keyboard" 2>/dev/null || true
}

if [[ "${1:-}" == "--uninstall" ]]; then
  kwriteconfig6 --file kwinrc --group Wayland --key InputMethod "$STOCK_DESKTOP"
  rm -f "$KB_DESKTOP" "$APPS/sp11-dictate.desktop" "$BIN/sp11-plasma-keyboard" "$BIN/sp11-dictate" "$BIN/sp11-key" "$APPS/sp11-key.desktop"
  rm -rf "$HOME/.local/share/sp11-keyboard" "$STATE"
  update-desktop-database "$APPS" 2>/dev/null || true
  reload; echo "Restored the stock Plasma Keyboard."; exit 0
fi

[[ -d "$STOCK/fallback" ]] || { echo "plasma-keyboard layouts not found at $STOCK" >&2; exit 1; }

# 1. Build the layout tree in a staging dir and lint it BEFORE touching any config.
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp -rL "$STOCK" "$STAGE/layouts"
rm -f "$STAGE"/layouts/en_US/*.fallback
for f in numbers digits dialpad handwriting; do cp "$STOCK/fallback/$f.qml" "$STAGE/layouts/en_US/$f.qml"; done
cp "$SRC/layouts/en_US/main.qml" "$STAGE/layouts/en_US/main.qml"
python3 -I "$SRC/gen-emoji-data.py" "$STAGE/layouts/en_US/EmojiData.js"
python3 -I "$SRC/make-symbols.py" "$STOCK/fallback/symbols.qml" "$STAGE/layouts/en_US/symbols.qml"
for f in main symbols; do
  if /usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml "$STAGE/layouts/en_US/$f.qml" 2>&1 | grep -qE '^Error'; then
    echo "QML error in $f.qml - not installing (your keyboard is unchanged):" >&2
    /usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml "$STAGE/layouts/en_US/$f.qml" 2>&1 | grep -A3 '^Error' >&2
    exit 1
  fi
done

# 2. Back up, then install.
mkdir -p "$BK" "$APPS" "$BIN" "$STATE"
cp -a ~/.config/kwinrc "$BK/" 2>/dev/null || true
cp -a ~/.config/mimeapps.list "$BK/" 2>/dev/null || true
rm -rf "$DEST"; mkdir -p "$(dirname "$DEST")"; mv "$STAGE/layouts" "$DEST"
rm -f "$STATE/disabled" "$STATE/crashes"
install -m 755 "$SRC/sp11-plasma-keyboard" "$BIN/sp11-plasma-keyboard"
install -m 755 "$SRC/sp11-dictate" "$BIN/sp11-dictate"
install -m 755 "$SRC/sp11-key" "$BIN/sp11-key"

cat > "$KB_DESKTOP" <<EOD
[Desktop Entry]
Name=Plasma Keyboard (SP11 Surface layout)
Exec=$BIN/sp11-plasma-keyboard
Type=Application
X-KDE-Wayland-VirtualKeyboard=true
Icon=input-keyboard-virtual
NoDisplay=true
EOD

# Mic key opens sp11-dictate://toggle -> this handler
cat > "$APPS/sp11-dictate.desktop" <<EOD
[Desktop Entry]
Name=SP11 Dictation toggle
Exec=$BIN/sp11-dictate toggle %u
Type=Application
NoDisplay=true
MimeType=x-scheme-handler/sp11-dictate;
EOD
update-desktop-database "$APPS" 2>/dev/null || true
# Ctrl/Alt/Win combos: sp11-key://29,46 -> ydotool
cat > "$APPS/sp11-key.desktop" <<EOD
[Desktop Entry]
Name=SP11 key combo
Exec=$BIN/sp11-key %u
Type=Application
NoDisplay=true
MimeType=x-scheme-handler/sp11-key;
EOD
update-desktop-database "$APPS" 2>/dev/null || true
xdg-mime default sp11-dictate.desktop x-scheme-handler/sp11-dictate 2>/dev/null
xdg-mime default sp11-key.desktop x-scheme-handler/sp11-key 2>/dev/null

# 3. Point KWin at it (stock one stays selectable in System Settings -> Virtual Keyboard).
kwriteconfig6 --file kwinrc --group Wayland --key InputMethod "$KB_DESKTOP"
reload
echo "Installed. Backup of old config: $BK"
echo "Tap a text field. If anything breaks the stock keyboard takes over automatically."
echo "Manual rollback any time: scripts/install-sp11-keyboard.sh --uninstall"
