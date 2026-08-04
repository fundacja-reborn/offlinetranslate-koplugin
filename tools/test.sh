#!/usr/bin/env bash
#
# Run the test suite (test/run.lua) on whatever Lua this machine has.
#
# The plugin runs on KOReader's LuaJIT, which is what CI votes on. Locally any
# Lua will do: the tests load the plugin's modules on stubs and are kept free of
# version-specific syntax on purpose, so a contributor never has to install a
# second interpreter to run them.
#
# The runner resolves its paths from the repository root, so it is started from
# there whatever directory the caller is in.
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

for candidate in lua luajit lua5.4 lua5.3 lua5.2 lua5.1 lua5.5; do
    if command -v "$candidate" >/dev/null 2>&1; then
        lua_bin=$candidate
        break
    fi
done

if [ -z "${lua_bin:-}" ]; then
    echo "No Lua interpreter found. Install one, for example:" >&2
    echo "  macOS:  brew install lua" >&2
    echo "  Debian: apt-get install lua5.4" >&2
    exit 1
fi

cd "$repo_root" || exit 1
exec "$lua_bin" test/run.lua
