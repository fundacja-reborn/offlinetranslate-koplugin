#!/usr/bin/env bash
#
# Check translation catalogs against the strings actually used in the code.
#
# The plugin ships its own catalogs (see offlinetranslate/i18n.lua), so nothing
# validates them at runtime: a missing key silently degrades to English and a
# stale key silently rots. This reports both, per catalog.
#
# Extraction is grep-based, not a Lua parser. It finds `_("...")` calls, also
# when the literal sits on the following line, and `["msgid"] =` catalog keys.
# Two conventions keep it honest:
#   - msgids are plain double-quoted literals (no [[long brackets]], no
#     concatenation),
#   - catalog entries use the `["msgid"] = "msgstr",` shape.
# i18n.lua itself is skipped: its doc comment shows example calls.
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
plugin_dir="$repo_root/offlinetranslate.koplugin"
l10n_dir="$plugin_dir/offlinetranslate/l10n"

used_msgids() {
    find "$plugin_dir" -name '*.lua' \
        -not -path "$l10n_dir/*" \
        -not -name 'i18n.lua' \
        -print0 \
        | xargs -0 cat \
        | tr '\n' ' ' \
        | grep -oE '_\([[:space:]]*"([^"\\]|\\.)*"' \
        | sed -E 's/^_\([[:space:]]*"//; s/"$//' \
        | sort -u
}

catalog_keys() {
    grep -oE '\["([^"\\]|\\.)*"\][[:space:]]*=' "$1" \
        | sed -E 's/^\["//; s/"\][[:space:]]*=$//' \
        | sort -u
}

# Read line by line rather than piping through sed: msgids contain spaces and
# punctuation, and this keeps each one intact whatever it holds.
bullet_list() {
    while IFS= read -r msgid; do
        echo "  - $msgid"
    done <<< "$1"
}

status=0
used=$(used_msgids)

if [ -z "$used" ]; then
    echo "No translatable strings found in $plugin_dir - is the extraction pattern still correct?" >&2
    exit 1
fi

for catalog in "$l10n_dir"/*.lua; do
    lang=$(basename "$catalog" .lua)
    keys=$(catalog_keys "$catalog")

    missing=$(comm -23 <(echo "$used") <(echo "$keys"))
    stale=$(comm -13 <(echo "$used") <(echo "$keys"))

    if [ -n "$missing" ]; then
        status=1
        echo "[$lang] missing translations:"
        bullet_list "$missing"
    fi
    if [ -n "$stale" ]; then
        status=1
        echo "[$lang] stale keys (no longer used in the code):"
        bullet_list "$stale"
    fi
    if [ -z "$missing" ] && [ -z "$stale" ]; then
        echo "[$lang] ok ($(echo "$keys" | grep -c '' ) keys)"
    fi
done

exit $status
