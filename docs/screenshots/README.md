# Screenshots

Taken on an Onyx Boox Page (e-ink, Android), KOReader with this plugin and
[Translator](https://github.com/DavidVentura/offline-translator) serving the
translation API on `127.0.0.1:5000`. Converted to greyscale and halved in size,
which costs nothing on images that were greyscale to begin with.

The book on screen is *Saturnin* by Zdeněk Jirotka, in Leszek Engelking's Polish
translation - Wydawnictwo Afera, Wrocław, and Karolinum Press, Prague, 2018,
ISBN 978-83-65707-22-2. Text © Zdeněk Jirotka - heirs, 2018; translation
© Leszek Engelking, 2018.

The passages are visible only as far as a screenshot of a reader inevitably
shows them, and they are here to explain how the software behaves rather than to
reproduce the text. A translation is a work in its own right, which is why the
translator is named alongside the author.

| File | What it shows |
| --- | --- |
| `selection-menu.png` | the one entry this plugin adds, next to the built-in Translate |
| `bubble.png` | a translation in a bubble over the selection it came from |
| `modal.png` | the full window used when a translation will not fit in a bubble, carrying the original |
| `settings.png` | everything the plugin can be configured to do |
| `selection-action.png` | the setting that skips the selection menu |
| `tools-menu.png` | where the plugin sits in KOReader's tools menu |

Not included in the distribution zip: `tools/package.sh` copies `README.md` into
it for the licence and copyright line, so the image links in that copy point at
nothing. Nobody renders that file, and shipping a quarter of a megabyte of PNG
to a reader to fix it would be the wrong trade.
