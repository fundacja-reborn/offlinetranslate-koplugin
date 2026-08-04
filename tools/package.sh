#!/usr/bin/env bash
#
# Build a distributable zip of the plugin.
#
# The archive carries LICENSE and README.md inside the plugin directory: under
# AGPL-3.0 the license has to travel with the code, and the plugin directory is
# the only thing a user copies onto a device.
#
# Usage:
#   tools/package.sh [output.zip]
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
out=${1:-"$repo_root/offlinetranslate.koplugin.zip"}

staging=$(mktemp -d)
trap 'rm -rf -- "$staging"' EXIT

cp -R "$repo_root/offlinetranslate.koplugin" "$staging/"
cp "$repo_root/LICENSE" "$repo_root/README.md" "$staging/offlinetranslate.koplugin/"

rm -f -- "$out"
(cd "$staging" && zip -qr "$out" offlinetranslate.koplugin -x '*.DS_Store')

echo "Wrote $out"
