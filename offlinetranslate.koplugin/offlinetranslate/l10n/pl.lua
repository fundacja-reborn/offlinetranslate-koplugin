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
    ["Provider: %1"] = "Dostawca: %1",
    ["Companion app"] = "Aplikacja towarzysząca",
    ["Server address"] = "Adres serwera",
    ["Server address: %1"] = "Adres serwera: %1",

    -- Settings menu: server address validation and the privacy warning
    ["%1 is not a valid server address. Enter a full URL, for example %2"] =
        "%1 nie jest poprawnym adresem serwera. Podaj pełny URL, na przykład %2",
    ["%1 is not an address on this device. Text you translate will leave it over the network."] =
        "%1 nie jest adresem na tym urządzeniu. Tłumaczony tekst opuści je przez sieć.",
    ["Use this address"] = "Użyj tego adresu",
}
