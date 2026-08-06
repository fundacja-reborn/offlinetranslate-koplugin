--[[--
Turns a normalized error code into a sentence a reader can act on.

Two rules hold for every message here: no raw error strings from the network
layer, and the address in play is part of the text. "Cannot reach the server" on
its own sends people looking at the server when what is wrong is a port they
changed weeks ago.

@module offlinetranslate.errors
--]]--

local BD = require("ui/bidi")
local Config = require("offlinetranslate/config")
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

--- What to do about it, for the one error where the plugin knows.
--
-- Separate from `Errors.message` because the two answer different questions and
-- are not always both wanted: where the caller can offer the fix itself - a
-- server it found on another port - telling the reader to go and start one
-- contradicts the offer standing right underneath it.
--
-- Only `unreachable` gets one. It is the error a fresh install produces before
-- anything else is in place, and the only one whose usual cause is a step that
-- was never taken rather than something that went wrong. Everywhere else the
-- honest answer is "ask the server", which is not advice.
--
-- @string|nil code normalized provider error code
-- @tparam[opt] table context endpoint
-- @treturn string|nil second line, or nil when there is nothing useful to add
function Errors.hint(code, context)
    if code ~= "unreachable" then
        return nil
    end
    -- An address off this device is one somebody chose on purpose, and the
    -- advice that fits a reader who has not installed a server yet would be
    -- wrong for them: there is nothing to switch on here. With no address to
    -- judge, loopback is the assumption to make - it is where this plugin
    -- points unless told otherwise.
    local endpoint = (context or {}).endpoint
    if endpoint and not Config.isLoopback(endpoint) then
        return _("Check that a translation server is running at that address and that this device can reach it.")
    end
    return _("Check that the translation app on this device is running and that its HTTP server is switched on.")
end

return Errors
