#!/usr/bin/env bash
#
# Check how the plugin's own modules are required.
#
# KOReader puts a plugin's directory at the front of package.path, and
# package.loaded is shared by the whole process (frontend/pluginloader.lua). A
# require("cache") from here would therefore resolve to whichever plugin loaded
# a module of that name first - silently, and differently depending on install
# order. Every module of ours lives in offlinetranslate/ and must be required
# with that prefix.
#
# Two things are checked:
#   1. no module of ours is required by its bare name,
#   2. every prefixed require points at a file that exists - a typo there only
#      shows up when the code path runs, which on a reader means in front of a
#      user.
#
# This reads the sources as text, so it cannot tell a require in code from one
# written inside a comment. That is the one constraint it puts on the code: do
# not spell out example requires that are not real ones.
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
plugin_dir="$repo_root/offlinetranslate.koplugin"
module_dir="$plugin_dir/offlinetranslate"

status=0

# Indent a block of matches. Read line by line rather than `sed 's/^/  /'`:
# what travels through here is source code, which holds every character sed
# would want escaping for, and this keeps each line exactly as it was. Same
# shape as bullet_list in check-i18n.sh.
indent() {
    while IFS= read -r line; do
        echo "  $line"
    done
}

# 1. Bare requires of names we own.
while IFS= read -r path; do
    name=$(basename "$path" .lua)
    if matches=$(grep -rn --include='*.lua' "require(\"${name}\")" "$plugin_dir"); then
        echo "Module required without the offlinetranslate/ prefix: ${name}"
        echo "$matches" | indent
        status=1
    fi
done < <(find "$module_dir" -name '*.lua' | sort)

# 2. Prefixed requires that point nowhere.
while IFS= read -r module; do
    if [ ! -f "$plugin_dir/${module}.lua" ]; then
        echo "Required module does not exist: ${module}"
        grep -rn --include='*.lua' "require(\"${module}\")" "$plugin_dir" | indent
        status=1
    fi
done < <(grep -rho --include='*.lua' 'require("offlinetranslate/[^"]*")' "$plugin_dir" \
    | sed 's/^require("//; s/")$//' | sort -u)

if [ "$status" -eq 0 ]; then
    echo "namespace ok"
fi
exit "$status"
