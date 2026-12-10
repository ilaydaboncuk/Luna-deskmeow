#!/bin/bash
# Builds DeskLoaf-luna.app into ./build (macOS 13+, Xcode Command Line Tools, Python 3.9+ with Pillow).
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -x .venv/bin/python ]]; then
    python3 -m venv .venv
    .venv/bin/python -m pip install -q -r tools/requirements.txt
fi
DESKLOAF_RUNTIME_DIR="$PWD/characters/luna" \
DESKLOAF_CHARACTER_ID="luna" \
DESKLOAF_OUTPUT_DIR="$PWD/build" \
DESKLOAF_PYTHON="$PWD/.venv/bin/python" bash app/build.sh
echo "Built: $PWD/build/DeskLoaf-luna.app"
