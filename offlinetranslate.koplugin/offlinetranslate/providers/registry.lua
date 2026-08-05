--[[--
Maps the provider id kept in the settings to an implementation, and binds it to
an endpoint.

Split from `config.lua` on purpose: config owns the settings side of a provider
(which one is selected, where each one listens), this owns the code. Providers
know nothing about the settings - they are handed an endpoint and its timeouts,
which is what lets the same code probe an address the user has not chosen yet.

Named `registry.lua`, not `init.lua`: KOReader gives a plugin the search path
`<plugin>/?.lua` and nothing else (`frontend/pluginloader.lua`), so there is no
`?/init.lua` pattern, and a directory cannot be required by its name alone.
Every module here is required by its file name.

@module offlinetranslate.providers.registry
--]]--

local LibreTranslate = require("offlinetranslate/providers/libretranslate")

--- One entry today, and the reason this table exists is that it may not stay
-- that way: the LibreTranslate API is what every local server currently speaks,
-- but a server that speaks something else only costs a file here and an id in
-- the settings.
local IMPLEMENTATIONS = {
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
