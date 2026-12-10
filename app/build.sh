#!/bin/bash
set -euo pipefail

app_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$app_dir/.." && pwd)"
runtime="${DESKLOAF_RUNTIME_DIR:-$repo_dir/characters/yoko/m1}"
output="${DESKLOAF_OUTPUT_DIR:-$app_dir/.build}"
is_default_yoko=0
if [[ -z "${DESKLOAF_RUNTIME_DIR:-}" && -z "${DESKLOAF_BEHAVIOR_FILE:-}" ]]; then is_default_yoko=1; fi
if [[ "$is_default_yoko" == 1 ]]; then
    behavior="$repo_dir/app/Characters/yoko.json"
else
    if [[ -z "${DESKLOAF_RUNTIME_DIR:-}" ]]; then
        echo "Generic character builds require DESKLOAF_RUNTIME_DIR." >&2
        exit 1
    fi
    if [[ -z "${DESKLOAF_OUTPUT_DIR:-}" || "$output" == "$app_dir/.build" ]]; then
        echo "Generic character builds require an explicit isolated DESKLOAF_OUTPUT_DIR." >&2
        exit 1
    fi
    behavior="${DESKLOAF_BEHAVIOR_FILE:-$runtime/behavior.json}"
    character_id="${DESKLOAF_CHARACTER_ID:-}"
    # Match the documented ASCII slug regardless of the shell locale.
    valid_character_id() {
        local LC_ALL=C
        [[ "$1" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ && ${#1} -le 48 ]]
    }
    if ! valid_character_id "$character_id"; then
        echo "Generic builds require DESKLOAF_CHARACTER_ID: 1-48 lowercase ASCII letters/digits with single hyphen separators." >&2
        exit 1
    fi
fi
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
if [[ "$is_default_yoko" == 0 && "$output" == "$app_dir/.build" ]]; then
    echo "Generic character builds require an explicit isolated DESKLOAF_OUTPUT_DIR." >&2
    exit 1
fi
mkdir -p "$output/module-cache"
staging="$(mktemp -d "$output/staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle_name="DeskLoaf.app"
if [[ "$is_default_yoko" == 0 ]]; then bundle_name="DeskLoaf-$character_id.app"; fi
bundle="$staging/$bundle_name"
python="${DESKLOAF_PYTHON:-python3}"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources/runtime"
cp "$app_dir/Info.plist" "$bundle/Contents/Info.plist"
if [[ "$is_default_yoko" == 0 ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.freakme83.deskloaf.character.$character_id" "$bundle/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName DeskLoaf-$character_id" "$bundle/Contents/Info.plist"
fi
cp "$runtime/runtime.json" "$bundle/Contents/Resources/runtime/"
if [[ -f "$behavior" ]]; then cp "$behavior" "$bundle/Contents/Resources/runtime/behavior.json"; fi
ditto "$runtime/sheets" "$bundle/Contents/Resources/runtime/sheets"
if [[ "$is_default_yoko" == 1 ]]; then
    "$python" "$repo_dir/tools/package_m31.py" "$bundle/Contents/Resources/runtime" "$repo_dir"
else
    if [[ ! -f "$behavior" ]]; then
        echo "Generic character builds require DESKLOAF_BEHAVIOR_FILE or runtime/behavior.json." >&2
        exit 1
    fi
    "$python" "$repo_dir/tools/validate_runtime.py" "$bundle/Contents/Resources/runtime"
fi

swiftc -O -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$output/module-cache" \
    "$app_dir"/Sources/*.swift -o "$bundle/Contents/MacOS/DeskLoaf"
if [[ "$is_default_yoko" == 0 ]]; then
    "$bundle/Contents/MacOS/DeskLoaf" --validate-character "$bundle/Contents/Resources/runtime/runtime.json" >&2
fi
codesign --force --sign - "$bundle"

destination="$output/$bundle_name"
if [[ -d "$destination/Contents" ]]; then
    # Preserve the bundle directory so Finder aliases retain its identity.
    mv "$destination/Contents" "$staging/previous-contents"
    if ! mv "$bundle/Contents" "$destination/Contents"; then
        mv "$staging/previous-contents" "$destination/Contents"
        exit 1
    fi
else
    mkdir -p "$destination"
    mv "$bundle/Contents" "$destination/Contents"
fi
printf '%s\n' "$destination"
