# Offline Translate for KOReader

A KOReader plugin that translates selected phrases and sentences with a neural
machine translation engine running **on your device**, and shows the result in a
bubble anchored to the selection.

No cloud service, no account, no text leaving the device.

> **Status: early development.** The repository currently holds the project
> skeleton and tooling. There is no usable release yet.

## What it does, and what it deliberately does not

| Selection | Handled by |
| --- | --- |
| a single word | KOReader's built-in StarDict dictionaries, untouched |
| two words or more | this plugin: "Translate (offline)" in the selection menu |

The plugin does not replace KOReader's dictionary path, does not override the
built-in `Translator`, and does not change what a long press on a single word
does. It adds one button, for the case dictionaries handle badly: phrases and
whole sentences.

## Requirements

- KOReader (desktop build for development, Android build on an e-ink device).
- A translation server reachable over loopback. Two protocols are supported:
  - **companion** - the HTTP contract this project defines, served by a local
    companion app that runs the NMT models (planned as a separate project).
  - **libretranslate** - the LibreTranslate API, convenient for development:

    ```bash
    tools/libretranslate.sh
    ```

The plugin never asks to turn on Wi-Fi: it only talks to `127.0.0.1`.

## Install

Copy `offlinetranslate.koplugin/` into the `plugins/` directory of your KOReader
data directory, then restart KOReader. For development on macOS:

```bash
tools/install-dev.sh
```

This symlinks the plugin into `~/Library/Application Support/koreader/plugins/`,
so edits are picked up on the next restart.

## Configuration

Everything has a working default, and the plugin runs without a configuration
file. Settings live in KOReader's settings directory, so they survive plugin
updates, and are edited from **Tools -> Offline translate**: provider, server
address, source and target language, connection test, translation cache.

## Language

The plugin's own interface follows the language configured in KOReader, falling
back to English. Translations live in
`offlinetranslate.koplugin/offlinetranslate/l10n/`; adding a language is one
file, no build step.

## Development

```bash
tools/test.sh                             # run the test suite
luacheck offlinetranslate.koplugin test   # static analysis
tools/check-i18n.sh                       # translation catalogs vs. strings in code
tools/check-namespace.sh                  # local modules are required with their prefix
tools/package.sh                          # build a distributable zip
```

The tests in `test/` load the plugin's own modules against stubs of the KOReader
API, with no test framework and no dependencies - any Lua interpreter runs them
in about a second. They cover what cannot be checked by using the plugin: how a
server's answer becomes an error message, the protocol handshake, where a bubble
is placed, which selections the plugin claims, and how it looks for a server.
Anything a reader can see is verified by hand instead.

## License

Copyright (C) 2026 Fundacja Reborn

This program is free software: you can redistribute it and/or modify it under the
terms of the GNU Affero General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version. It is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY. See [LICENSE](LICENSE) for the full text.

AGPL-3.0-or-later is KOReader's own license, which is what a plugin loaded into
its process has to be.
