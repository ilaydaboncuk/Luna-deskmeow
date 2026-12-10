#!/bin/bash
set -euo pipefail

app_dir="$(cd "$(dirname "$0")" && pwd)"
output="$app_dir/.build"
mkdir -p "$output/module-cache"
runtime="$output/test-runtime"
rm -rf "$runtime"
mkdir -p "$runtime"
cp "$app_dir/../characters/yoko/m1/runtime.json" "$runtime/runtime.json"
cp -R "$app_dir/../characters/yoko/m1/sheets" "$runtime/sheets"
python="${DESKLOAF_PYTHON:-python3}"
"$python" "$app_dir/../tools/test_package_m31.py"
"$python" "$app_dir/../tools/package_m31.py" "$runtime" "$app_dir/.."
sources=()
for source in "$app_dir"/Sources/*.swift; do
    [[ "${source##*/}" == main.swift ]] || sources+=("$source")
done
swiftc -module-cache-path "$output/module-cache" "${sources[@]}" \
    "$app_dir"/Tests/*.swift -o "$output/prototype-checks"
"$output/prototype-checks" "$runtime/runtime.json" "$app_dir/Characters/yoko.json" \
    "$app_dir/../characters/yoko/m1/runtime.json"
