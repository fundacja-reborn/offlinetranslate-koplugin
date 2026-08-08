# Decisions

Why this plugin is built the way it is. Each entry is a decision that shaped the
code, what it was weighed against, and what it costs.

This file exists because the answer to "why on earth is it done like that"
should outlive the commit that did it - especially in a plugin that lives inside
someone else's application and has to survive its releases. If you are about to
change something here, this is the argument you are arguing with.

---

## 1. A local server, never a cloud one

**Decision.** The plugin talks to a translation server over HTTP on
`127.0.0.1`. There is no cloud provider and none will be added.

**Why.** The point of the plugin is that the text you read never leaves your
device. A cloud fallback would quietly undo that on exactly the days the local
server is not running - which is precisely when you would not notice.

**Rejected.** A `googletranslate` provider. KOReader already ships that code, so
it would have been almost free, and that is what makes it worth refusing
explicitly rather than by omission.

**Cost.** Nothing works until you have a translation server on the device.

## 2. The gesture decides: a long press is the dictionary's, a drag is this plugin's

**Decision.** What a reader drags a selection over is translated, be it ten words
or one. A long press goes to KOReader's StarDict dictionaries, untouched. The
only selection the plugin passes over is one with no word in it at all.

**Why not count words instead.** That was the first rule here - "two words or
more is a phrase, one word belongs to the dictionaries" - and the argument for it
still holds: dictionaries give inflections, senses and examples, and machine
translation is better at what they handle badly. What the count could not see is
that the reader has already said which of the two they want, with the gesture. It
also produced an answer nobody wanted: **a dragged single word reached neither**.
KOReader only calls a selection `is_word_selection` when it came from a press
that never moved (`ReaderHighlight:onHold`; any pan clears it), so a word dragged
over is dispatched as an ordinary selection - to the menu, which by itself does
nothing. Two readers' reports in one morning, first `self-efficacy` and then
`Todd's`, were the same fault seen through whatever the word-counting rule
happened to say that day.

**Rejected.** Sending a dragged single word straight to the dictionary instead.
It keeps the old rule intact, but the selection menu is the only way to highlight
or copy one word, and that path would have been closed to reach an answer the
long press already gives.

**Cost.** Somebody who drags across one word with "translate right away" on gets
a translation where a dictionary entry would have been better. It costs them one
tap: the bubble carries a button back to the selection menu, and the long press -
the gesture readers actually use for a definition - is untouched (3).

**What this does not decide.** Translating a word and marking one are different
things. Marks come from the tally of dictionary lookups, which needs no
translation at all, only the knowledge that the lookup happened. See 20 and 21.

## 3. Nothing that a reader already relies on is overridden

**Decision.** No override of `Translator`, no change to the built-in "Translate"
button, no change to the dictionary path, no change to what a long press does.
The plugin adds one button to the selection menu and one entry to the tools
menu.

**Why.** A plugin that changes existing behaviour is a plugin that gets blamed
for every unrelated thing that breaks. Someone who installs this and does not
use it should not be able to tell it is there.

## 4. Never `NetworkMgr`

**Decision.** HTTP calls go out directly, without KOReader's network manager.

**Why.** `NetworkMgr` exists to ask about turning Wi-Fi on. Loopback traffic
needs no network, and a prompt about Wi-Fi for a request to `127.0.0.1` would be
both wrong and alarming on an e-reader.

**Consequence.** An endpoint that is *not* on the device is still allowed - you
may run the server on your own machine - but setting one is confirmed once,
explicitly, because it means the text leaves the device.

## 5. Every call runs in a subprocess, through `Trapper`

**Decision.** Translations, connection tests, server probing and language
listing all run inside `Trapper:dismissableRunInSubprocess`.

**Why.** A server that is not answering must not freeze the reader, and a tap
has to be able to abandon the wait. On an e-reader a frozen UI is
indistinguishable from a crashed device.

**Cost.** The call runs in a fork, so anything it learns dies with it. Nothing
below the UI keeps state between calls, and anything the parent needs - a
translation to put in the cache, a server to remember - comes back as a return
value and is applied on this side.

## 6. The result goes in a bubble, and falls back to a modal

**Decision.** A finished translation is shown in a bubble anchored over the
selection. When it does not fit - more than four lines, or not enough room above
or below - a full modal is used instead, carrying the original text too.

**Why.** The sentence the translation came from is the context you need to read
it. A modal covers exactly that. But a bubble that does not fit is worse than a
modal, and a modal that hides the original leaves you with nothing to compare
against.

**One button, and which one depends on the door the reader came through.** In
auto mode (7) the selection menu never opened and is owed to them: without that
way back, selecting a phrase would no longer reach highlighting, copying or a
note at all, so it wins the slot outright. Otherwise, a translation that came
back out of the cache is one they have looked up before, and it carries
"Learned" (20) - the same offer the underline makes, for a reader who arrived at
the same phrase through the selection menu instead. That is the only way to it
for a phrase they have highlighted, where the underline cannot be tapped. A
translation made just now carries no button: being asked whether you have
learned a phrase in the same breath as being told what it means is not a
question anybody needs.

## 7. Translating straight from a selection is opt-in, and wraps a core method

**Decision.** Off by default. When on, finishing a dragged selection translates
it instead of opening the selection menu, and every result carries a button back
to that menu.

**Why it is a wrapper.** KOReader decides what a finished selection does in a
closed `if/elseif` over `default_highlight_action`, and the list of actions is a
local table in that file. There is no extension point, so the only way in is to
wrap `ReaderHighlight:onShowHighlightMenu` - on the **instance**, so it dies with
the document and cannot affect another reader window.

**The conditions that make it defensible:** off by default; the patch is removed
when the document closes; if a KOReader release renames the method, this one
feature disables itself and the rest of the plugin keeps working; and everything
the plugin does not claim falls through to the original untouched.

**Rejected.** A Dispatcher action (that is a gesture, not a post-selection
behaviour) and patching the class (it would reach every reader window).

**Long term.** This should be replaced by an extension point in KOReader itself.

## 8. Local modules are namespaced, and required at the top of the file

**Decision.** Every module of this plugin lives in `offlinetranslate/` and is
required with that prefix: `require("offlinetranslate/translator")`.

**Why.** KOReader puts a plugin's own directory at the front of `package.path`,
and `package.loaded` is shared by the whole process. A `require("cache")` would
resolve to whichever plugin loaded a module of that name first - silently, and
differently depending on install order. `tools/check-namespace.sh` enforces this.

**And at the top of the file**, never lazily inside a callback: the plugin loader
restores `package.path` right after loading, so by the time a callback runs, the
path is gone. KOReader's own modules can be required lazily, and are, where that
keeps something expensive out of the startup path.

## 9. The plugin ships its own translations, not `gettext`

**Decision.** `offlinetranslate/i18n.lua` plus one Lua table per language in
`offlinetranslate/l10n/`.

**Why.** KOReader's `gettext` serves a single text domain, so strings from a
plugin outside its tree never reach it. English is the source language: the msgid
*is* the English string, so a missing translation degrades to English rather
than to an empty screen.

**Cost.** Nothing validates the catalogs at runtime, so `tools/check-i18n.sh`
does it in CI, reporting both missing and orphaned keys.

## 10. Settings and cache live outside the plugin directory

**Decision.** Both go in KOReader's settings directory, not next to the code.

**Why.** They have to survive a plugin update, which on a reader often means
deleting the directory and copying a new one in.

**And a missing settings file is never a reason for anything not to work.** Every
setting has a working default, and an unreadable file degrades to defaults.

## 11. The translation cache is keyed by server, and cleared by hand

**Decision.** The key is provider, endpoint, language pair and normalized text.
Two selections that differ only in where the line broke are one entry.

**What that covers, and what it does not.** Being pointed at a different server,
or asked for a different pair, gives different answers - the key handles both. A
server that quietly upgrades its models underneath does not, and cannot: the
LibreTranslate API reports nothing that identifies the model, so there is
nothing to compare against. "Clear remembered translations" in the menu is the
answer, and it is one tap.

**Two limits, not one:** 5000 entries and 2 MB. Entries alone is the wrong
measure when someone translates long sentences - 5000 of those is a file too
large to rewrite at every suspend.

**Written behind, not through.** The cache reaches disk when KOReader flushes
settings or closes a document, not once per phrase. Losing an entry costs one
repeated translation; writing after every phrase costs a flash of the screen.

## 12. The language list comes from the server, every time

**Decision.** The two language pickers ask the server what it can do
(`Provider:listLanguages()`), rather than showing a list built into the plugin.
The list is fetched on every open, not cached for the session.

**Why.** Translation apps download language packs one at a time, so what can be
translated is a property of one installation, not of the API. A built-in list
would offer languages that device does not have, and the mistake would only
surface later as a failed translation. Fetching every time is the same argument:
someone who does not find their language, downloads the pack and comes back has
to see it appear.

**Rejected.** A static fallback list for when the server is unreachable. It would
let you pick a language your device cannot do, turning a readable "no server"
into an unexplained "no model" a minute later.

**Targets are narrowed** to what the chosen source can reach. A server that
reports no targets at all narrows nothing: unknown is not the same answer as
none.

## 13. Providers are uniform, synchronous, and do not raise

**Decision.** A provider is handed an endpoint and its timeouts, and returns
either a value or one of a fixed set of error codes: `unreachable`, `timeout`,
`model_missing`, `bad_response`, `server_error`. It never reads the settings and
never raises.

**Why.** The set of error codes is a contract, because the UI has to be able to
say each one in a sentence a reader understands. Adding a code is a deliberate
act, not a side effect of a new provider.

**And why the endpoint is passed in:** the same code can then be pointed at an
address nobody has chosen, which is what makes it possible to go looking for a
server.

## 14. One provider, and the layer around it stays anyway

**Decision.** The only implementation is the LibreTranslate API. A second
contract was designed, implemented and carried for a while - a companion app
this project was going to write, with its own JSON shapes and a protocol version
negotiated on connect. It was deleted before the first release. The registry,
the provider id in the settings and the id in every cache key stayed.

**Why it went.** The app that contract was written for turned out to already
exist, written by somebody else, and to speak the LibreTranslate API. A contract
with no implementation is not an abstraction, it is a second code path that
every future change has to be correct in, tested against, and reasoned about -
paid for permanently against a benefit nobody had asked for.

**What went with it.** The protocol handshake, the `loading` error code, and
cache invalidation keyed on the engine a server reports - the LibreTranslate API
reports no engine, so that mechanism had nothing left to fire on. Clearing the
cache by hand is the honest replacement, and it is one tap.

**Why the layer stayed.** Deleting the seam as well would save a few dozen lines
now and cost a rewrite the first time some other local server speaks something
else. As it stands, a second provider is a file and an id.

## 15. The plugin goes looking for a server, but only after a failure

**Decision.** When a call cannot reach its server, the plugin probes loopback
addresses - the configured one and the built-in default - and offers what it
finds.

**Why only then.** No scanning at startup, none in the background, and nothing
off the device. An address on the network is one somebody chose on purpose, and
probing it would mean reaching outside without being asked.

**Why at all.** An address typed one digit wrong is exactly the case where the
server is running and the plugin cannot see it, and "cannot reach the server"
is a useless thing to say when the server is listening two ports away.

## 16. No dependencies, and no binaries

**Decision.** Only what KOReader already ships: `socket.http`, `ltn12`,
`rapidjson`, its widgets. Pure Lua, no build step, no compiled parts.

**Why.** The plugin has to install by copying a directory onto a reader, and to
keep working across KOReader releases and firmware updates on hardware nobody
can test on.

## 17. Tests live in the repository, without a framework

**Decision.** `test/run.lua` plus stubs of the KOReader modules the plugin
touches. No framework, no dependencies; any Lua interpreter runs it in about a
second.

**Why.** The tests cover what using the plugin cannot check: how a server's
answer becomes an error message, where a bubble is placed, which selections the
plugin claims, how it looks for a server. Everything visible on screen is
checked by hand instead.

**Cost.** The stubs have to be kept honest against KOReader's real API. A stub
that quietly drifts turns a green run into a lie.

## 18. Exporting is two tab-separated columns, and nothing else

**Decision.** "Export remembered translations" writes the current language pair
to `clipboard/offlinetranslate-<source>-<target>.tsv`: two columns, tab
separated, no header row, no dates, no language columns. The file is replaced on
every export.

**Why tabs.** A phrase carries a comma far more often than it carries a tab, so
a TSV needs no quoting rules at all - taking tabs and newlines out of a field is
the whole of the escaping, and a quoting bug in a file somebody imports once and
trusts afterwards is expensive. Anki expects a tab by default, which is what
makes "export to CSV" and "export to Anki" one feature instead of two.

**Why two columns.** Anki maps columns onto the fields of a note. A third column
of language codes arrives as a third field, and the two-field note everybody
starts with then either refuses the file or fills the wrong side of the card.
The pair goes in the file name, where nothing has to parse it.

**Why one pair.** A deck holding both directions at once asks the wrong question
half the time.

**Why no dates.** The cache holds none: `used` is a counter that orders
evictions, not a clock. Adding one would change the format of a file that
released versions already write, for a column nobody asked for.

**Rejected.** An `.apkg` file - a zip around a SQLite database, two dependencies
this plugin does not have. And writing each translation into the KOReader
highlight instead, which would let the core exporter carry it away for free to
nine destinations: it edits somebody's annotations, which is the class of thing
this plugin promised not to touch, and it would still miss every translation
made without creating a highlight, which is most of them.

## 19. AGPL-3.0-or-later

**Decision.** The same licence as KOReader, which is what code loaded into its
process has to be. `LICENSE` stays the canonical AGPL text, byte for byte, with
the copyright holder named in `README.md` instead.

**Why not in `LICENSE`.** GitHub identifies a licence by matching the file
against a known template. Any added line breaks the match, and the repository
then shows "Other" instead of "AGPL-3.0".

## 20. Marks come out of the cache, not out of a new record

**Decision.** A phrase translated once is underlined wherever it turns up again,
in every book rather than only the one it was met in. The marks are read from
the translation cache; nothing is collected to produce them. Off until switched
on.

**Why the cache is the right source.** Meeting an expression again, recognizing
that you have met it before, and eventually finding you no longer need the
translation is what learning by reading looks like, and it happens between
lookups rather than during one - which is the part a translation window cannot
do for you. The cache already holds exactly the phrases somebody stopped on, so
the feature needs no second record of what the reader does. That matters in a
plugin whose first promise is that nothing leaves the device: the honest way to
avoid a log of somebody's reading is not to keep one.

**And it is why the cache is global rather than per book.** Otherwise it saves
a model some seconds; here it is the whole feature, because an expression met in
one novel is worth marking when it appears in the next.

**The document is never asked where a phrase is.** `findText` scans the whole
book for one pattern, so asking it once per remembered phrase would cost one
book scan per page turn per phrase - dominated by the phrases that are not
there, which is nearly all of them. The question is turned around: the page is
asked once for the text it is showing, matching happens here against an index
keyed by the first word, and only phrases the page really contains go back to
the document for their position, where the scan stops almost immediately.
One hash lookup per word on the page, and the cost does not grow with the cache.
Measured on the target device with an index of 5000 phrases: 1-2 ms per page
turn, against 9-12 ms for the shape this avoids.

**Which means both sides have to agree on where a word ends.** They did not, for
every book set in real typography. `util.splitToWords` splits on `[%s%p]+`, and
Lua's `%p` and `%s` are `ispunct` and `isspace` in the C locale: they know ASCII
and nothing else. A page reading `“self-efficacy` therefore holds a word spelled
`“self`, a phrase filed under `self` was invisible on it, and the same went for
every curly quote, guillemet, en dash, em dash, ellipsis and non-breaking space
in the book - which is to say, for most of the punctuation actually printed in
one. `offlinetranslate/words.lua` puts a plain space in their place before
tokenizing, and is the same tokenizer that answers whether a selection holds a
word at all (2), so that "what is a word" has one answer in this plugin. It
stays on top of `util.splitToWords`
rather than replacing it, because that function splits CJK character by
character, which is the only reason a mark in those scripts can be found at all.

**Off by default.** It changes what a page looks like, and that is the
definition of a regression for somebody who did not ask for it.

**The index is keyed on the source language and deliberately not on the
endpoint**, though the cache key holds one. Being pointed at a different server
must not silently extinguish every mark in the book.

**A tap is claimed only where a mark actually is.** The plugin registers touch
zones around `readerhighlight_tap` so that the order is settled here instead of
by whichever module registered first - and then hands priority straight back in
the handler, where it can be decided by what is under the finger. A selection in
progress wins, and so does a highlight the reader made themselves: somebody's
own annotation outranks a mark derived from a translation. Anything that is not
a mark turns the page exactly as before.

**And drawing follows the tap.** A mark under one of the reader's own highlights
is not painted. The tap there has already been given away, so the dots would
promise something no finger can reach, and a phrase carrying a highlight and an
underline at once reads as a fault rather than as information. Line by line
rather than phrase by phrase, so the dots stop exactly where the tap does: a
highlight over one line of a phrase leaves the other line marked, and still
tappable. The question is asked while painting, because a highlight is made and
unmade without the page ever changing.

**Highlighting forgets nothing.** A highlight says "this passage matters", not "I
know this phrase", and readers highlight sentences precisely because those were
the hard ones. Deleting the entry on a highlight would also be irreversible and
global: the cache is shared by every book, the mark would go out in all of them,
and the phrase would leave the list and the export where a hard sentence
somebody marked is the best row there is. Take the highlight away and the mark
comes back.

**Searching leaves something behind.** crengine natively highlights what
`findText` finds, the way KOReader's own search does, so without cleaning up
after it the last phrase looked for stays sitting on the page looking selected.
It has one selection rather than one per caller, which is why the mark pass
clears it and the reader's own selection is restored afterwards.

**"Learned", not "Delete".** Forgetting is what the plugin does; what the reader
is doing is saying they are done with this one. The button takes the mark out of
every book at once, and writes immediately - unlike the list, where entries are
dropped in runs.

**Cost.** Matching is literal, with no lemmatization: "the old man" does not
light up on "the old men", and a heavily inflecting language hides more of these
than English does. What survives that are short fixed expressions, which is
where a phrase translation earns its keep in the first place. Reflowable formats
only - paged documents take their words and rectangles from a different call,
with its own failure modes. Twenty marks on a page is the cap, and it is logged
when it bites, because a silent cap reads afterwards as "everything was
covered".

## 21. Marked words come from watching the dictionary, never from taking it over

**Decision.** Single words are underlined on the same terms as phrases (20), and
found and drawn by the same code, but the plugin learns about them by
listening to `WordLookedUp` - the event
`ReaderDictionary:stardictLookup` broadcasts for every lookup it makes. Nothing
in the dictionary path is wrapped, overridden or replaced, and the handler
returns nothing so the event carries on to whoever is next (the vocabulary
builder, among others).

**Why an event and not a translation.** Marking a word needs no translation,
only the knowledge that the reader has looked it up before. That keeps 2 and 3
intact: a long press still opens the dictionary it always opened, and the answer
still comes from StarDict rather than from an NMT model asked to do a
dictionary's job.

**Why a threshold, and why it is a setting.** A word is underlined after being
looked up N times, N = 2 by default. One lookup is curiosity; two is a word that
has already defeated the reader once, which is the one worth marking. It is a
setting - unlike the cache limit in 11 - because it is a number anybody can form
an opinion about: its effect is visible on the very next page. It is also the
dial that governs what this feature costs, since everything expensive here
scales with how many marks land on a page.

The tally counts every lookup from the first whatever the threshold is, so
raising it hides marks and lowering it brings them straight back, without
rewriting anything.

**Nothing is counted while the feature is off.** Collecting a record of what
somebody looks up against the day they might enable this would be the wrong
instinct in a plugin whose first priority is that nothing leaves the device.

**Why importing KOReader's history is a menu item.** With a threshold of two the
feature shows nothing until the same word has been looked up twice since it was
switched on, which reads as broken. KOReader's own `lookup_history.lua` already
holds the answer, so it can be counted in - read only, never written. It is not
automatic because that file records the word and the book title but not the
language, so everything imported is stamped with the language configured at the
time. The reader is the one who knows what they have been reading.

**Whole words, which crengine cannot search for.** Its search flags cover
diacritics, hyphens and spaces; there is no whole-word option short of a regular
expression. So the page text supplies two numbers: how many times it holds the
word as a word, and how many times it holds those letters at all - "man" inside
"human" included. The second bounds the search, because that is the order
crengine returns hits in; where the two disagree, each hit is checked with
`getWordFromPosition`, which is the call a long press makes. Where they agree,
which is the ordinary case, nothing extra is asked of the document.

A document that cannot answer that question loses the ambiguous marks rather
than guessing. An underline in the wrong place reads as a bug; a missing one
reads as a word not looked up often enough.

**A word the page tokenizer splits in two** - "self-efficacy", "don't" - can
never be one of the page's own words, so asking the page how many times it holds
that word answered nothing, every time, and a hyphenated word looked up twenty
times stayed bare. Those are counted by what stands on either side of them
instead. The page's own words still answer for everything else, because they are
also what makes a word findable in a script that has no spaces in it.

**"Learned" goes in the dictionary popup.** `ReaderDictionary:addToDictButtons`
is a documented extension point for plugins, which is how `vocabbuilder` adds
its own button; ours is `conditional`, so it appears only on words this plugin
is actually underlining. Without it the two kinds of mark would not behave
alike - a tapped phrase offers "Learned" in its bubble and a tapped word would
offer nothing.

**A word is underlined everywhere it stands on the page**, the moment it crosses
the threshold, on the page its definition is open over. That is the state the
next page event reaches anyway; marking the one occurrence under the reader's
finger and leaving its neighbours bare, until a page turn made for something
else fills them in, reads as the plugin changing its mind about them.

Which means a full refresh, and a refresh searches - and searching ends in
`clearSelection`, taking the highlight that lookup is about with it. Two things
make that affordable. The selection is given back afterwards, from the xpointers
`ReaderHighlight` is still holding, the same way it is given back under a bubble
(decision 22). And the rectangles the popup places itself by are worked out
before the plugin hears about the lookup at all, so nothing a search does can
move the definition off the word.

A search can still lose this word: a hit may come back without rectangles, and
an ambiguous one is dropped rather than guessed at. Everywhere else a missing
underline reads as a word not looked up often enough - here it would read as
nothing having happened, in front of somebody who has just asked what the word
means. So the mark placed from the selection stays, as the answer for that case
alone, and is replaced by the real one at the next page event.

**Forgetting a mark takes every occurrence of it off the screen**, one screen
region per underline. Neither the bubble nor the dictionary popup sits over the
words it is about, so nothing repaints them by itself; and one region around all
of them would be the size of the page when two occurrences fall in opposite
corners, which is a full refresh in all but name.

**Cost, accepted knowingly.** More marks on a page means more taps intercepted
before they can turn it. The threshold is the mitigation, and it is in the
reader's hands.

**Rejected.** Reading `vocabbuilder.koplugin`'s SQLite database, which holds the
same words with review schedules on top. It is another plugin's schema, that
plugin can be switched off, and coupling to it fails the question this project
asks of every decision: does it survive the next KOReader release.

## 22. The selection is given back on every way out, by identity

**Decision.** Every exit from a translation clears the selection it was about: a
closed bubble, a dismissed wait, a dismissed search for a server, a selection
refused for being too long. What decides is identity - is this still the
selection this bubble is about - and never a field of KOReader's own.

The bubble's button is the one exit that does not clear on its own, because the
way back to the selection menu is about that very selection (6). Everything else
put behind that button has to hand it back itself, and "Learned" does.

**Why identity.** The bubble used to decide by reading
`highlight.highlight_dialog`, copied from core's own translation path, where it
is safe because the selection menu is still open underneath it. Nothing nils
that field when the reader taps the menu away, so after the first dismissed menu
the bubble stopped clearing anything for the rest of the document. That is worse
than a stale flag: `ReaderHighlight:onTap` reads a tap taken while `hold_pos` is
still set as one ending a long press, so a selection nobody cleared goes on to
answer every tap in the document with the same bubble, on any phrase, on any
word, on the next page too. Identity has no state to go stale, and it covers a
case the old guard never did - a bubble left open behind a newer one no longer
clears the selection the reader has just made.

**Rejected.** Nilling core's field ourselves. It is core's bookkeeping, and
writing to it is a monkey-patch by another name, which 3 rules out.

**A dismissed wait gives the page back; a failure opens the menu.** A tap that
says "stop" is answered with the page, and that is what core does for a
cancelled dictionary lookup (`ReaderDictionary:stardictLookup`,
`lookupCancelled`). A failure keeps leading to the selection menu instead: it is
not the reader's doing, and there is still something to be done about it.
