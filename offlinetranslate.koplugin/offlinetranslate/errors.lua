--[[--
Turns a normalized error code into a sentence a reader can act on.

Two rules hold for every message here: no raw error strings from the network
layer, and the address in play is part of the text. "Cannot reach the server" on
its own sends people looking at the server when what is wrong is a port they
changed weeks ago.

@module offlinetranslate.errors
--]]--

local BD = require("ui/bidi")
local T = require("ffi/util").template
local _ = require("offlinetranslate/i18n")

local Errors = {}

--- @string|nil code normalized provider error code
-- @tparam[opt] table context endpoint, source_lang, target_lang
-- @treturn string
function Errors.message(code, context)
    context = context or {}
    -- An address is left-to-right whatever the UI language is.
    local endpoint = BD.ltr(context.endpoint or "")

    if code == "unreachable" then
        return T(_("Cannot reach the translation server at %1."), endpoint)
    elseif code == "timeout" then
        return _("The translation server did not respond in time.")
    elseif code == "model_missing" then
        return T(_("No model installed for translating from %1 to %2."),
            context.source_lang or "", context.target_lang or "")
    elseif code == "server_error" then
        return _("The translation server reported an error.")
    end

    -- `bad_response`, and anything unaccounted for: something answered on that
    -- address, but not something this plugin can read.
    return _("The translation server sent an unexpected response.")
end

return Errors
