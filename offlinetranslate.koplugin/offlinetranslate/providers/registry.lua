--[[--
Maps the provider id kept in the settings to an implementation, and binds it to
an endpoint.

Split from `config.lua` on purpose: config owns the settings side of a provider
(which one is selected, where each one listens), this owns the code. Providers
know nothing about the settings - they are handed an endpoint and its timeouts,
which is what lets the same code probe an address the user has not chosen yet.

Named `registry.lua`, not `init.lua`: KOReader gives a plugin the search path
`<plugin>/?.lua` and nothing else (`frontend/pluginloader.lua`), so there is no
`?/init.lua` pattern to make `require("offlinetranslate/providers")` resolve.
Every module here is required by its file name.

@module offlinetranslate.providers.registry
--]]--

local Companion = require("offlinetranslate/providers/companion")
local LibreTranslate = require("offlinetranslate/providers/libretranslate")

local IMPLEMENTATIONS = {
    [Companion.id] = Companion,
    [LibreTranslate.id] = LibreTranslate,
}

local Registry = {}

--- Builds a provider bound to an endpoint.
--
-- @string id provider id as stored in the settings
-- @tparam table opts endpoint, block_timeout, total_timeout
-- @treturn table|nil provider, nil for an id with no implementation
function Registry.create(id, opts)
    local implementation = IMPLEMENTATIONS[id]
    if not implementation then
        return nil
    end
    -- The options table becomes the instance: methods come from the
    -- implementation, the endpoint and its timeouts stay per instance.
    return setmetatable(opts or {}, { __index = implementation })
end

return Registry
