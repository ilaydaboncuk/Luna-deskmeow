#!/bin/bash
# Double-click this file to build your desk pet and open it.
# It installs nothing outside this folder except the finished app (in Applications).
cd "$(dirname "$0")" || exit 1
clear
NAME="$(cat pet/name.txt 2>/dev/null || echo 'your pet')"
ID="$(cat pet/id.txt)"
echo "🐾  Making $NAME for your Mac..."
echo

fail() {
    echo
    echo "❌  $1"
    echo "Please take a screenshot of this window and show it to your AI assistant."
    read -r -p "Press Enter to close."
    exit 1
}

if ! xcode-select -p >/dev/null 2>&1; then
    echo "macOS needs its free developer tools first."
    echo "A window will open: click \"Install\", wait until it says it's done,"
    echo "then double-click this file again."
    xcode-select --install >/dev/null 2>&1
    read -r -p "Press Enter to close."
    exit 0
fi

if [ ! -x .venv/bin/python ]; then
    echo "Preparing (only the first time, needs internet)..."
    python3 -m venv .venv >/dev/null 2>&1 || fail "Could not prepare Python."
    .venv/bin/python -m pip install -q --disable-pip-version-check Pillow >/dev/null 2>&1 \
        || fail "Could not download a small helper (Pillow). Check your internet connection."
fi

echo "Building the app..."
DESKLOAF_RUNTIME_DIR="$PWD/pet" DESKLOAF_CHARACTER_ID="$ID" DESKLOAF_OUTPUT_DIR="$PWD/build" \
DESKLOAF_PYTHON="$PWD/.venv/bin/python" bash app/build.sh >build.log 2>&1 \
    || { tail -20 build.log; fail "The build did not finish."; }

APP="DeskLoaf-$ID.app"
pkill -f "$APP" >/dev/null 2>&1; sleep 1
if ditto "build/$APP" "/Applications/$APP" 2>/dev/null; then
    TARGET="/Applications/$APP"
else
    TARGET="$PWD/build/$APP"
fi
open "$TARGET"
osascript -e "tell application \"System Events\" to delete (every login item whose name is \"DeskLoaf-$ID\")" >/dev/null 2>&1
osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$TARGET\", hidden:false}" >/dev/null 2>&1

echo
echo "✅  $NAME is on your desktop! Look at the bottom of your screen."
echo "    She starts automatically when you log in."
echo "    Menu: click \"DeskLoaf\" in the menu bar at the top of the screen."
echo "    To remove her: quit from that menu, delete $APP from Applications,"
echo "    and remove it in System Settings → General → Login Items."
echo
read -r -p "Press Enter to close this window."
