#!/usr/bin/env bash
#
# Build a distributable zip of the plugin.
#
# The archive carries LICENSE and README.md inside the plugin directory: under
# AGPL-3.0 the license has to travel with the code, and the plugin directory is
# the only thing a user copies onto a device.
#
# The name carries the version from _meta.lua, which is the only place it is
# written down. Read with grep rather than by loading the file: _meta.lua starts
# by requiring the plugin's i18n module, which needs KOReader's search path.
#
# Usage:
#   tools/package.sh [output.zip]
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

version=$(grep -oE '^[[:space:]]*version[[:space:]]*=[[:space:]]*"[^"]+"' \
    "$repo_root/offlinetranslate.koplugin/_meta.lua" | grep -oE '"[^"]+"' | tr -d '"')
if [ -z "$version" ]; then
    echo "No version in offlinetranslate.koplugin/_meta.lua - refusing to build an unnamed zip." >&2
    exit 1
fi

out=${1:-"$repo_root/offlinetranslate.koplugin-$version.zip"}

# Templated rather than a bare `mktemp -d`: on macOS that ignores TMPDIR and
# insists on the per-user folder, which is not always writable.
staging=$(mktemp -d "${TMPDIR:-/tmp}/offlinetranslate.XXXXXX")
trap 'rm -rf -- "$staging"' EXIT

cp -R "$repo_root/offlinetranslate.koplugin" "$staging/"
cp "$repo_root/LICENSE" "$repo_root/README.md" "$staging/offlinetranslate.koplugin/"

rm -f -- "$out"
(cd "$staging" && zip -qr "$out" offlinetranslate.koplugin -x '*.DS_Store')

echo "Wrote $out (version $version)"
