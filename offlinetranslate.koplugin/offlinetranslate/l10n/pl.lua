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
    ["Provider: %1"] = "Dostawca: %1",
    ["Companion app"] = "Aplikacja towarzysząca",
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
    ["Testing connection…"] = "Testowanie połączenia…",
    ["Looking for a translation server…"] = "Szukanie serwera tłumaczeń…",
    ["Found %1 at %2. Use it instead?"] = "Znaleziono %1 pod adresem %2. Użyć go zamiast tego?",
    ["Use this server"] = "Użyj tego serwera",
    ["Connected to %1 at %2."] = "Połączono z %1 pod adresem %2.",
    ["Engine: %1"] = "Silnik: %1",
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
    ["The translation server is still loading models. Try again in a moment."] =
        "Serwer tłumaczeń wczytuje modele. Spróbuj ponownie za chwilę.",
    ["The server at %1 speaks a newer protocol than this plugin. Update the plugin."] =
        "Serwer pod adresem %1 używa nowszej wersji protokołu niż ta wtyczka. Zaktualizuj wtyczkę.",
    ["The server at %1 speaks an older protocol than this plugin. Update the server."] =
        "Serwer pod adresem %1 używa starszej wersji protokołu niż ta wtyczka. Zaktualizuj serwer.",
}
