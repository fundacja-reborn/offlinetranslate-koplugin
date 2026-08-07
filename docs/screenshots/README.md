# Screenshots

Taken on an Onyx Boox Page (e-ink, Android), KOReader with this plugin and
[Translator](https://github.com/DavidVentura/offline-translator) serving the
translation API on `127.0.0.1:5000`.

Processed with:

```bash
magick <shot>.png -colorspace Gray -resize 50% -strip \
    -bordercolor '#808080' -border 3 PNG8:<name>.png
```

Greyscale and half size cost nothing on images that were greyscale to begin
with - 996 KB became 276 KB. The border is part of the file rather than styling
in the README because GitHub strips `style` from HTML in markdown, and a white
screenshot on a white page has no edge otherwise. Grey rather than black so it
reads on a dark theme too. Match it when adding a new screenshot.

Menu shots are cropped to the menu before any of that, with `+repage`, first in
the command. The page under a menu is not what they are about, and every book
that shows on screen is a book to name below. The crop height is the bottom rule
of the menu, so it differs per shot: `1264x1300+0+0` for `export.png`,
`1264x1307+0+0` for `settings.png`, `1264x762+0+0` for `words-submenu.png`.

`learned-in-dictionary.png` is not cropped. The popup standing over the page is
the point of it, and the book underneath is the public-domain one.

Two books appear on screen.

*Saturnin* by Zdeněk Jirotka, in Leszek Engelking's Polish translation -
Wydawnictwo Afera, Wrocław, and Karolinum Press, Prague, 2018,
ISBN 978-83-65707-22-2. Text © Zdeněk Jirotka - heirs, 2018; translation
© Leszek Engelking, 2018.

*Three Men in a Boat* by Jerome K. Jerome, 1889, which is in the public domain.

The passages are visible only as far as a screenshot of a reader inevitably
shows them, and they are here to explain how the software behaves rather than to
reproduce the text. A translation is a work in its own right, which is why the
translator is named alongside the author.

| File | What it shows |
| --- | --- |
| `selection-menu.png` | the one entry this plugin adds, next to the built-in Translate |
| `bubble.png` | a translation in a bubble over the selection it came from |
| `modal.png` | the full window used when a translation will not fit in a bubble, carrying the original |
| `marked-phrases.png` | phrases looked up before, underlined where they turn up again, and one of them tapped |
| `marked-words.png` | both kinds of mark on one page: words looked up in a dictionary and phrases translated |
| `remembered-list.png` | everything remembered for the pair being read, alphabetically |
| `settings.png` | everything the plugin can be configured to do |
| `words-submenu.png` | the settings for marking words looked up in a dictionary |
| `learned-in-dictionary.png` | KOReader's dictionary popup with the plugin's one added button |
| `export.png` | where a file of remembered translations went, said in full |
| `selection-action.png` | the setting that skips the selection menu |
| `tools-menu.png` | where the plugin sits in KOReader's tools menu |

Not included in the distribution zip: `tools/package.sh` copies `README.md` into
it for the licence and copyright line, so the image links in that copy point at
nothing. Nobody renders that file, and shipping a quarter of a megabyte of PNG
to a reader to fix it would be the wrong trade.
