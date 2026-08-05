#!/usr/bin/env bash
#
# Link the plugin into a KOReader installation for development.
#
# KOReader discovers extra plugins in "<data dir>/plugins" (see
# frontend/pluginloader.lua: PluginLoader:_discover). On a macOS desktop build
# the data dir is "~/Library/Application Support/koreader" when KOReader runs in
# multi-user mode, otherwise it is the directory KOReader was started from.
#
# Usage:
#   tools/install-dev.sh                       # macOS default data dir
#   tools/install-dev.sh <koreader-data-dir>   # explicit target
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
plugin_src="$repo_root/offlinetranslate.koplugin"

data_dir=${1:-"$HOME/Library/Application Support/koreader"}
plugins_dir="$data_dir/plugins"
target="$plugins_dir/offlinetranslate.koplugin"

if [ ! -d "$data_dir" ]; then
    echo "KOReader data dir not found: $data_dir" >&2
    echo "Start KOReader once so it creates the directory, or pass the path as an argument." >&2
    exit 1
fi

if [ -e "$target" ] && [ ! -L "$target" ]; then
    echo "Refusing to replace $target: it exists and is not a symlink." >&2
    exit 1
fi

mkdir -p "$plugins_dir"
ln -sfn "$plugin_src" "$target"

echo "Linked $target"
echo "     -> $plugin_src"
echo "Restart KOReader to load the plugin."
