--[[--
What the runner and the stubs share: the fake network's answers, the requests it
recorded, and the warnings the plugin logged.

A module rather than globals, for the same reason the plugin has none: a global
write is invisible until something else breaks. `run.lua` replaces these tables
between cases, and the stubs read them when they are called, so replacing works.

@module test.stubs.state
--]]--

return {
    --- Map from "METHOD path" or "METHOD url" to `{code, body}` or `{err}`.
    responses = {},
    --- Every request the fake network was handed, in order.
    requests = {},
    --- Every message the plugin passed to `logger.warn`.
    warnings = {},
    --- Every region the plugin asked UIManager to repaint, in order. What
    -- matters about them is the count and the size: a plugin on an e-ink screen
    -- has to say which lines changed, not repaint the page.
    repaints = {},
    --- The "disk" behind LuaSettings: path -> last flushed contents.
    files = {},
    --- How many times anything was flushed, so write-behind can be checked.
    flushes = 0,
    --- What the plugin builds its settings path out of. Nothing is written
    -- there: the LuaSettings stub keeps settings in memory.
    settings_dir = os.getenv("TMPDIR") or "/tmp",
    --- What the plugin builds an export path out of. This one is a real
    -- directory holding a real file for the length of one test: the export is
    -- the only thing in the plugin that writes with `io`, and a stub for that
    -- would only be a test of the stub.
    data_dir = os.getenv("TMPDIR") or "/tmp",
}
