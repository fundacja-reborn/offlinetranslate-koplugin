#!/usr/bin/env bash
#
# Run LibreTranslate as the local development backend.
#
# Bound to 127.0.0.1 on purpose: this is a loopback service for the desktop
# KOReader build, not something to expose on the LAN. The named volume keeps
# downloaded models between runs (first start downloads them).
#
# Usage:
#   tools/libretranslate.sh              # en,pl on port 5000
#   PORT=5001 LANGS=en,pl,de tools/libretranslate.sh
#
set -euo pipefail

port=${PORT:-5000}
langs=${LANGS:-en,pl}

exec docker run --rm -it \
    -p "127.0.0.1:${port}:5000" \
    -v libretranslate-models:/home/libretranslate/.local \
    libretranslate/libretranslate --load-only "$langs"
