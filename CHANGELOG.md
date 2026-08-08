# Changelog

What changed in each release, short enough to read in one sitting. The
[release pages][releases] carry the longer story, with screenshots. Dates are
release dates, and the numbers follow [semantic versioning][semver] - why the
leading zero is still there is explained in the [README](README.md).

Every release so far upgrades in place: copy the new `offlinetranslate.koplugin`
directory over the old one and restart KOReader. Settings and remembered
translations live in KOReader's settings directory, outside the plugin, and no
release has moved or rewritten them.

[releases]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases
[semver]: https://semver.org/

## [0.6.0] - 2026-08-08

The plugin does what it is for without being asked first. Four defaults change,
and every one of them is still a switch in **Tools → Offline translate**.

### Changed

- **A selection translates as you let go, with no menu in between.** Until 0.5.x
  a dragged selection opened KOReader's selection menu and the translation was an
  entry in it. Nothing is taken away: every translation carries a **Selection
  menu** button, and everything this mode declines - a tapped highlight, a
  selection with no word in it, one past the length limit, a translation that
  failed - opens the menu exactly as before. One thing has not changed: if
  KOReader's own **Long-press on text** is set to anything other than "Ask with
  popup dialog", that setting still wins and this one does nothing.
- **Underlining is on out of the box**, for remembered phrases and for words you
  look up alike. Both switches were off until 0.5.x. The argument that kept them
  off - that changing what a page looks like is a regression for a reader who
  never asked for it - was aimed at the wrong reader: the one who never wanted a
  changed page is the one who never installed a translation plugin.
- **A word is underlined from the first lookup**, not the second. A word you had
  to look up is a word you did not know, which is the whole of what a mark
  claims. **Underline after** still raises it to two, three or five if you would
  rather mark only the words that keep defeating you.
- Dictionary lookups are therefore counted from the moment the plugin is
  installed. That record stays on the device, like everything else here, and
  KOReader has been keeping a lookup history of its own all along - it is the
  same one **Import from KOReader's lookup history** reads.

**Upgrading from 0.5.x changes what selecting text does, and what a page looks
like.** If you left these switches alone, dragging out a selection will translate
it and underlines will start appearing once you restart. Every one of them is a
tap away in **Tools → Offline translate**, and nothing that has been counted or
remembered is touched either way.

## [0.5.0] - 2026-08-08

The gesture decides what gets translated, and marks survive the punctuation
books are actually set in.

### Added

- **A translation that comes back from memory always carries "Learned"**,
  whichever door you opened it through. For a phrase you had also highlighted,
  forgetting it used to mean four dialogs ending in a bubble with no button on
  it. ([#43])

### Changed

- **A selection you drag out is translated whatever its length.** Dragging over
  a single word used to open the selection menu and do nothing else: the plugin
  turned single words down on the grounds that dictionaries are better at them.
  The gesture decides now. A long press still goes straight to the dictionaries
  and never reaches this plugin, so nothing is taken away from them; a drag is
  somebody asking for the thing they dragged over. ([#46])

### Fixed

- **Punctuation as books actually print it no longer hides a phrase.** A
  remembered phrase standing behind a curly quotation mark, a guillemet, a dash
  or a non-breaking space was never underlined, because Lua's idea of
  punctuation covers ASCII and nothing else. For the same reason a word the
  plugin had to split in two - "self-efficacy" - never reached the underlining
  threshold however often you looked it up. ([#46])
- **A word you look up is underlined everywhere it stands on the page**, at the
  moment it crosses the threshold rather than after the next page turn - which
  read as the plugin changing its mind. "Learned" now takes away every one of
  its underlines too, instead of leaving the second one on screen. ([#45])
- **A word broken across a line end** was underlined by one line running margin
  to margin under the lower half of it. Both halves are underlined now, each
  under itself. ([#44])
- **A phrase you highlight yourself stops being marked.** With "translate right
  away" on, the only route to a plain highlight runs through the bubble, so such
  a phrase ended up carrying a grey highlight and a dotted underline at once -
  and the underline could not be tapped, because a tap on KOReader's own
  highlight is handed back to KOReader untouched. The dots stop where a
  highlight sits, line by line, so a highlight covering one line of a phrase
  leaves the other line marked and still tappable. Take the highlight away and
  the mark comes back: highlighting says "this passage matters", not "I know
  this phrase". ([#43])

### Documentation

- This file.
- A row of quick links at the top of the README, for people arriving from the
  release page to install the thing rather than to read about it. ([#42])
- Two decisions that had shaped the code without ever reaching `DECISIONS.md`
  are written down there. ([#42])

## [0.4.1] - 2026-08-07

### Fixed

- **A translated selection could take over every tap in the book.** After a
  bubble closed, the selection sometimes stayed alive on the page, and from then
  on every tap - on another phrase, on empty space, even after turning the page
  - brought that same bubble back instead of turning the page. Only closing and
  reopening the book cleared it. The selection is now handed back on every way
  out of a translation, including the ones that previously had no answer for it:
  a cancelled wait, a cancelled search for a server, a selection past the length
  limit, and a server error. ([#40])

### Changed

- **Cancelling the wait clears the selection and does not open the selection
  menu.** A server *error* still opens it: a tap that says "stop" should give
  you the page back, while an error is not your doing, so the words you selected
  are kept.

## [0.4.0] - 2026-08-07

### Added

- **Single words looked up in a dictionary are underlined too**, on the same
  terms as translated phrases: look one up twice and it gets the same faint
  dotted underline wherever it turns up, in every book. Tapping it opens the
  dictionary popup, which carries "Learned" to drop the word everywhere at once.
  Nothing in the dictionary path is wrapped or overridden. ([#38])
- **"Underline after" sets the number of lookups**, two by default. Every lookup
  is counted from the first whatever the setting says, so raising the threshold
  hides marks and lowering it brings them straight back.
- **Import from KOReader's lookup history** counts in every dictionary lookup
  you have ever made, so the feature is not blank on the day you switch it on.
  Read, never written.
- Off until you ask for it, and while it is off the plugin does not count what
  you look up at all.

### Changed

- The dotted underline is easier to see: square dots with one dot of air between
  them, instead of thin dots with two.

## [0.3.0] - 2026-08-06

### Added

- **Tools → Offline translate → Export remembered translations** writes what is
  remembered for the language pair you are reading into
  `koreader/clipboard/offlinetranslate-<pair>.tsv`. Two columns, phrase and
  translation, which is what **Anki** imports into a two-field note - no add-on,
  no conversion, no separator to choose. Exporting again replaces the file
  rather than growing it, and only the pair you are reading goes in. The file is
  written on the reader; what becomes of it after that is yours to decide.
  ([#34])

## [0.2.3] - 2026-08-06

### Changed

- **Tapping "Server address" explains the address above the field**: this is the
  device itself, so the translation server is an app on the same reader. 0.2.2
  put that behind a long press, which only helps somebody who already suspects
  it is there. The long-press help stays for anyone who does go looking.
  ([#32])

## [0.2.2] - 2026-08-06

### Added

- **A long press on "Server address" says what that address is**: `127.0.0.1`
  means this device and nowhere else, which is why the plugin never asks to turn
  on Wi-Fi and why your text has nowhere to go. ([#30])

### Documentation

- The README no longer claims the translation server survives closing the app.
  It survives Home and switching to KOReader, but swiping it out of the
  recent-apps list kills it. The setup steps also name the switch in Translator
  exactly as it reads on screen.

## [0.2.1] - 2026-08-06

### Changed

- **A failed call names the missing step**, not only the address it tried.
  Pointed at this device, it says to check that the translation app is running
  with its HTTP server on; pointed at a machine on your network - which is
  something you only ever set on purpose - it says to check that a server is
  running there and can be reached from the reader. The first problem reported
  from outside the project was the old message: a diagnosis with no next step.
  ([#29])

## [0.2.0] - 2026-08-06

Phrases you have looked up before.

### Added

- **Translations are remembered across books, and underlined wherever they turn
  up.** Translate a phrase once and it gets a faint dotted underline whenever it
  appears again, in that book and in the next one. ([#26])
- **A tap on an underlined phrase brings its translation straight back**, with
  nothing to select first. The bubble carries "Learned", which forgets the
  phrase and takes its underline out of every book at once. ([#27])
- **Tools → Offline translate → Remembered translations** is the same collection
  away from the page: what is kept for the language pair you are reading, in
  alphabetical order, one tap to see a translation and one more to drop it.
  Other pairs are a row away rather than gone. ([#24])
- Both new behaviours are off until you turn them on. Underlining changes what a
  page looks like, which is the definition of a regression for anyone who never
  asked for it.

### Known limits

- Matching is literal: "the old man" is not recognized in "the old men", and a
  language that inflects heavily hides more of these than English does. What
  survives that are short fixed expressions, which is where a phrase translation
  earns its keep anyway.
- Underlining works in EPUB and other reflowable formats, not in PDF.

## [0.1.0] - 2026-08-05

First release.

- Translates a selection with a neural machine translation engine running on
  your device, and shows the result in a bubble anchored over the selection.
  Single words are left to KOReader's built-in StarDict dictionaries.
- Talks only to `127.0.0.1`, over the LibreTranslate API. No cloud service, no
  account, no text leaving the device, and no request to turn on Wi-Fi.
- **The language lists come from the server**, fetched each time you open them,
  so a pack you download in the translation app shows up without restarting
  anything.
- **Translating straight from a selection**, skipping the selection menu, is off
  by default - and stays inactive if KOReader's own long-press action is set to
  anything other than "Ask with popup dialog". That setting wins, deliberately.
- **The plugin offers to go looking** when nothing answers at the configured
  address, and can be pointed at whatever port it finds.
- What you select is what gets translated, and nothing more: no extension to
  sentence boundaries. The reasoning for this and every other choice is in
  [DECISIONS.md](DECISIONS.md).

[0.6.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.6.0
[0.5.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.5.0
[0.4.1]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.4.1
[0.4.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.4.0
[0.3.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.3.0
[0.2.3]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.2.3
[0.2.2]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.2.2
[0.2.1]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.2.1
[0.2.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.2.0
[0.1.0]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/releases/tag/v0.1.0

[#24]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/24
[#26]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/26
[#27]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/27
[#29]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/29
[#30]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/30
[#32]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/32
[#34]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/34
[#38]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/38
[#40]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/40
[#42]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/42
[#43]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/43
[#44]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/44
[#45]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/45
[#46]: https://github.com/fundacja-reborn/offlinetranslate-koplugin/pull/46
