#!/usr/bin/env bash
#
# Run both linters CI runs: luacheck over the plugin and the tests, shellcheck
# over these scripts.
#
# Prefers whatever is installed, and falls back to the containers CI uses. That
# fallback is not a convenience: on the machine this plugin is developed on,
# neither linter can be run natively. Homebrew ships only Lua 5.5, where luacheck
# itself fails to load (it assigns to a loop variable, which 5.5 made const), and
# the shell linter is not installed there at all. A check that only ever runs in
# CI is a check you learn about from a red main.
#
# (A comment line starting with the shell linter's own name is read as a
# directive to it, which is why this one talks around the word.)
#
# The container images are pinned to what .github/workflows/ci.yml uses, so a
# green run here means a green run there.
#
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root" || exit 1

status=0

# Being on PATH is not enough: the luacheck Homebrew installs sits on Lua 5.5,
# where it dies on its own `require`. Asking it for its version costs nothing and
# tells the difference between installed and usable.
usable() {
    command -v "$1" >/dev/null 2>&1 && "$1" --version >/dev/null 2>&1
}

have_docker() {
    if command -v docker >/dev/null 2>&1; then
        return 0
    fi
    echo "Neither $1 nor docker is usable here - install one:" >&2
    echo "  $2" >&2
    return 1
}

run_luacheck() {
    if usable luacheck; then
        luacheck offlinetranslate.koplugin test
        return
    fi
    have_docker luacheck "luarocks install luacheck   (needs Lua 5.4 or older)" || return 1
    docker run --rm -v "$repo_root:/w" -w /w \
        --entrypoint luacheck pipelinecomponents/luacheck \
        offlinetranslate.koplugin test
}

run_shellcheck() {
    if usable shellcheck; then
        shellcheck tools/*.sh
        return
    fi
    have_docker shellcheck "brew install shellcheck" || return 1
    # The image mounts the working directory at /mnt and runs there.
    docker run --rm -v "$repo_root:/mnt" koalaman/shellcheck:stable tools/*.sh
}

run_luacheck || status=1
run_shellcheck || status=1

if [ "$status" -eq 0 ]; then
    echo "lint ok"
fi
exit "$status"
