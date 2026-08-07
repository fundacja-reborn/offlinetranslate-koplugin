--[[--
Polish catalog. Keys are the English source strings (msgids) used in the code.

Conventions checked by tools/check-i18n.sh: one entry per line in bracket-key
form, msgid exactly as written in the code. Placeholders (%1, %2) must survive
translation - a dropped one is a runtime bug, not a cosmetic issue.

@module offlinetranslate.l10n.pl
--]]--

return {
    -- Plugin metadata
    ["Offline translate"] = "Tłumaczenie offline",
    ["Translates multi-word selections with a local NMT server and shows the result in a bubble above the selection."] =
        "Tłumaczy zaznaczenia wielowyrazowe lokalnym serwerem NMT i pokazuje wynik w dymku nad zaznaczeniem.",

    -- Settings menu
    ["Translate from: %1"] = "Tłumacz z: %1",
    ["Translate into: %1"] = "Tłumacz na: %1",
    ["Loading languages…"] = "Wczytywanie języków…",
    ["The translation server has no models installed."] =
        "Serwer tłumaczeń nie ma zainstalowanego żadnego modelu.",
    ["This server cannot translate anything from %1."] =
        "Ten serwer nie potrafi tłumaczyć z języka %1 na żaden inny.",
    ["Server address"] = "Adres serwera",
    ["Server address: %1"] = "Adres serwera: %1",
    ["After selecting two or more words: %1"] = "Po zaznaczeniu dwóch lub więcej słów: %1",
    ["Open the selection menu"] = "Otwórz menu zaznaczenia",
    ["Translate right away"] = "Tłumacz od razu",

    -- Settings menu: server address validation and the privacy warning
    ["%1 is not a valid server address. Enter a full URL, for example %2"] =
        "%1 nie jest poprawnym adresem serwera. Podaj pełny URL, na przykład %2",
    ["%1 is not an address on this device. Text you translate will leave it over the network."] =
        "%1 nie jest adresem na tym urządzeniu. Tłumaczony tekst opuści je przez sieć.",
    ["Use this address"] = "Użyj tego adresu",

    -- Selection menu and the translation itself
    ["Translate (offline)"] = "Przetłumacz (offline)",
    ["Translating…"] = "Tłumaczenie…",
    ["Translation (%1 → %2)"] = "Tłumaczenie (%1 → %2)",
    ["Original:"] = "Oryginał:",
    ["Selection menu"] = "Menu zaznaczenia",
    ["The selection is too long: %1 characters, the limit is %2."] =
        "Zaznaczenie jest za długie: %1 znaków, limit to %2.",

    -- Connection test and looking for a server after a failure
    ["Test connection"] = "Testuj połączenie",
    ["Remember translations"] = "Zapamiętuj tłumaczenia",
    ["Clear remembered translations (%1)"] = "Wyczyść zapamiętane tłumaczenia (%1)",

    -- Marking remembered phrases in the text
    ["Underline remembered phrases"] = "Podkreślaj zapamiętane frazy",

    -- Marking words looked up in a dictionary
    ["Words you looked up"] = "Sprawdzone słowa",
    ["Underline them on the page"] = "Podkreślaj je na stronie",
    ["While this is off the plugin does not count what you look up at all."] =
        "Gdy to jest wyłączone, wtyczka w ogóle nie liczy tego, co sprawdzasz.",
    ["Underline after: %1"] = "Podkreślaj po: %1",
    ["Every word you look up"] = "Każdym sprawdzeniu",
    ["Looking it up %1 times"] = "%1 sprawdzeniach",
    ["Words underlined now (%1)"] = "Aktualnie podkreślane (%1)",
    ["Clear looked-up words (%1)"] = "Wyczyść sprawdzone słowa (%1)",
    ["Learned (looked up %1 times)"] = "Już umiem (sprawdzone %1 razy)",
    ["Show all languages (%1 more)"] = "Pokaż wszystkie języki (jeszcze %1)",
    ["All languages"] = "Wszystkie języki",

    -- Taking over KOReader's own record of dictionary lookups
    ["Import from KOReader's lookup history"] = "Importuj z historii słownika KOReadera",
    ["KOReader records every dictionary lookup. Importing counts those as if the plugin had been watching."] =
        "KOReader zapisuje każde sprawdzenie w słowniku. Import liczy je tak, jakby wtyczka obserwowała je od początku.",
    ["Count every word in KOReader's lookup history as looked up in %1?"] =
        "Policzyć każde słowo z historii słownika KOReadera jako sprawdzone w języku %1?",
    ["Import"] = "Importuj",
    ["Imported %1 lookups of %2 new words."] = "Zaimportowano %1 sprawdzeń, w tym %2 nowych słów.",
    ["KOReader has no lookup history to import."] =
        "KOReader nie ma historii słownika do zaimportowania.",

    -- The list of remembered translations
    ["Remembered translations (%1)"] = "Zapamiętane tłumaczenia (%1)",
    ["Remembered translations"] = "Zapamiętane tłumaczenia",
    ["Learned"] = "Już umiem",
    ["Show all language pairs (%1 more)"] = "Pokaż wszystkie pary językowe (jeszcze %1)",
    ["All language pairs"] = "Wszystkie pary językowe",

    -- Export to a file
    ["Export remembered translations"] = "Eksportuj zapamiętane tłumaczenia",
    ["No remembered translations from %1 to %2."] = "Brak zapamiętanych tłumaczeń z %1 na %2.",
    ["Saved %1 → %2 to:"] = "Zapisano %1 → %2 do:",
    ["Could not save %1."] = "Nie udało się zapisać %1.",

    ["Testing connection…"] = "Testowanie połączenia…",
    ["Looking for a translation server…"] = "Szukanie serwera tłumaczeń…",
    ["Found %1 at %2. Use it instead?"] = "Znaleziono %1 pod adresem %2. Użyć go zamiast tego?",
    ["Use this server"] = "Użyj tego serwera",
    ["Connected to %1 at %2."] = "Połączono z %1 pod adresem %2.",
    ["Model for translating from %1 to %2 is installed."] =
        "Model do tłumaczenia z %1 na %2 jest zainstalowany.",

    -- Error messages, one per normalized provider error code
    ["Cannot reach the translation server at %1."] =
        "Nie można połączyć się z serwerem tłumaczeń pod adresem %1.",
    ["The translation server did not respond in time."] =
        "Serwer tłumaczeń nie odpowiedział na czas.",
    ["No model installed for translating from %1 to %2."] =
        "Brak zainstalowanego modelu do tłumaczenia z %1 na %2.",
    ["The translation server sent an unexpected response."] =
        "Serwer tłumaczeń zwrócił nieoczekiwaną odpowiedź.",
    ["The translation server reported an error."] = "Serwer tłumaczeń zgłosił błąd.",

    ["127.0.0.1 is this device itself: the server is an app on this reader, not one on the network."] =
        "127.0.0.1 to samo to urządzenie: serwer jest aplikacją na czytniku, nie maszyną w sieci.",
    ["Cancel"] = "Anuluj",
    ["OK"] = "OK",

    -- What to do about it, when there is something to do
    ["Check that the translation app on this device is running and that its HTTP server is switched on."] =
        "Sprawdź, czy aplikacja tłumacząca na tym urządzeniu działa i ma włączony serwer HTTP.",
    ["Check that a translation server is running at that address and that this device can reach it."] =
        "Sprawdź, czy pod tym adresem działa serwer tłumaczeń i czy to urządzenie może się z nim połączyć.",
}
