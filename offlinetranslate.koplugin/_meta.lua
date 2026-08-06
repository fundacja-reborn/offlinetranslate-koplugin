local _ = require("offlinetranslate/i18n")

return {
    fullname = _("Offline translate"),
    description = _(
        "Translates multi-word selections with a local NMT server and shows the result in a bubble above the selection."),
    -- KOReader does not read this, and that is the point: it makes this file the
    -- one place the version is written down, for `tools/package.sh` and for
    -- anyone holding an unpacked copy with no git history to ask. Semantic
    -- versioning; the leading zero stays until the HTTP contract has stopped
    -- moving.
    version = "0.2.3",
}
