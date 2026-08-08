--[[--
KOReader modules the plugin touches, reduced to what the tests need.

Loaded by `run.lua` before any plugin module, because `package.loaded` is what
makes `require("util")` resolve to this instead of to KOReader's, which is not
here. Anything copied from KOReader is marked as such: a stub that quietly drifts
from the real behaviour turns a green run into a lie.

@module test.stubs.koreader
--]]--

local state = require("state")

local function register(name, module)
    package.loaded[name] = module
    return module
end

register("logger", {
    dbg = function() end,
    info = function() end,
    warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring((select(i, ...)))
        end
        state.warnings[#state.warnings + 1] = table.concat(parts, " ")
    end,
})

register("util", {
    trim = function(str) return (str:gsub("^%s+", ""):gsub("%s+$", "")) end,
    -- Copied from frontend/util.lua: this one decides which selections the
    -- plugin claims, so the harness has to see the same string the reader does.
    cleanupSelectedText = function(text)
        text = text:gsub("^[\n%s]*", "")
        text = text:gsub("[\n%s]*$", "")
        text = text:gsub("%s*\n%s*", "\n")
        text = text:gsub("%s%s+", " ")
        return text
    end,
    -- The real one folds case through utf8proc, so it handles "Śmierć". This
    -- one is ASCII-only, which is why nothing in the tests asks it to fold a
    -- non-ASCII capital: a stub that pretended otherwise would make a green run
    -- a lie about the one thing this function exists for.
    stringLower = function(str) return str and str:lower() end,
    -- Copied from frontend/util.lua: it decides how both the page and the
    -- remembered phrases are cut into words, so the two have to agree here the
    -- same way they do on a device. Separators come back along with the words.
    splitToWords = function(text)
        local words = {}
        local from = 1
        while from <= #text do
            local start, stop = text:find("[%s%p]+", from)
            if not start then
                words[#words + 1] = text:sub(from)
                break
            end
            if start > from then
                words[#words + 1] = text:sub(from, start - 1)
            end
            words[#words + 1] = text:sub(start, stop)
            from = stop + 1
        end
        return words
    end,
    splitToChars = function(text)
        local chars = {}
        for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            chars[#chars + 1] = char
        end
        return chars
    end,
    -- The real one walks UTF-8 sequences; replacing every high byte that is not
    -- part of a valid sequence is close enough to exercise the call site.
    fixUtf8 = function(str, replacement)
        return (str:gsub("[\192-\255][\128-\191]*", function(sequence)
            local lead = sequence:byte()
            local expected = lead < 224 and 2 or (lead < 240 and 3 or 4)
            if #sequence == expected then return sequence end
            return replacement
        end):gsub("[\128-\191]", replacement))
    end,
})

register("ui/bidi", {
    ltr = function(str) return str end,
    -- The real one reorders the parts of a path for a right-to-left interface.
    -- In a left-to-right one it hands back what it was given, which is what the
    -- tests read.
    filepath = function(path) return path end,
})

register("ffi/util", {
    template = function(str, ...)
        local args = { ... }
        return (str:gsub("%%(%d)", function(index)
            return tostring(args[tonumber(index)] or "")
        end))
    end,
    -- The real one is C `strcoll`, which folds case and diacritics by locale.
    -- This is a byte comparison, so the tests can check *that* the list is
    -- sorted and never *how* a locale collates - pretending otherwise here
    -- would make a green run a claim nobody verified.
    strcoll = function(a, b) return a < b end,
})

register("datastorage", {
    getSettingsDir = function() return state.settings_dir end,
    -- Where an export lands. The real one is the data directory made absolute;
    -- KOReader creates the `clipboard` subdirectory under it at startup.
    getFullDataDir = function() return state.data_dir end,
})

-- LuaSettings, with the one behaviour the cache is built around: what has been
-- saved is only on disk once it has been flushed. Copying in and out is what
-- makes that true here - sharing the table would let an unflushed change look
-- persisted, and the write-behind test would pass while proving nothing.
local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, item in pairs(value) do
        out[key] = copy(item)
    end
    return out
end

local LuaSettings = {}
function LuaSettings:open(path)
    return setmetatable({ path = path, data = copy(state.files[path]) or {} },
        { __index = LuaSettings })
end
function LuaSettings:readSetting(key) return self.data[key] end
function LuaSettings:saveSetting(key, value)
    self.data[key] = value
    return self
end
function LuaSettings:flush()
    state.files[self.path] = copy(self.data)
    state.flushes = state.flushes + 1
    return self
end
register("luasettings", LuaSettings)

-- LuaData, which is how KOReader stores its own dictionary lookup history. Only
-- ever read by the plugin, so only reading is stubbed - and it reads out of the
-- same fake filesystem LuaSettings writes into, which is what lets a test put a
-- history there and import it.
local LuaData = {}
function LuaData:open(path, name)
    return setmetatable({ path = path, name = name, data = copy(state.files[path]) or {} },
        { __index = LuaData })
end
function LuaData:readSetting(key) return self.data[key] end
register("luadata", LuaData)

register("socket", {
    skip = function(n, ...) return select(n + 1, ...) end,
})

-- Events are values that carry a name and its arguments; ReaderUI decides what
-- happens to them. The plugin only ever makes one (to hand a marked word to the
-- dictionaries), so that is all this needs to be.
local Event = {}
function Event:new(name, ...)
    return setmetatable({ handler = "on" .. name, args = { ... } },
        { __index = Event })
end
register("ui/event", Event)

-- Enough of the widget layer to load main.lua and call the pure parts of it.
local WidgetContainer = {}
function WidgetContainer:extend(subclass)
    subclass = subclass or {}
    subclass.extend = self.extend
    return setmetatable(subclass, { __index = self })
end
register("ui/widget/container/widgetcontainer", WidgetContainer)
register("ui/uimanager", {
    show = function() end,
    close = function() end,
    setDirty = function(_self, _widget, mode, region)
        state.repaints[#state.repaints + 1] = { mode = mode, region = region }
    end,
})
register("ui/widget/infomessage", { new = function(_self, o) return o end })
register("ui/widget/confirmbox", { new = function(_self, o) return o end })

register("ltn12", {
    source = { string = function(str) return str end },
})

-- The widget layer the bubble is built on, in its own file: it is a different
-- kind of fake (geometry with made-up metrics) than the rest of this one.
require("koreader_widgets")

-- The fake network. run.lua fills state.responses: a map from
-- "METHOD path" to either {code = n, body = "…"} or {err = "connection refused"}.
-- Every request is appended to state.requests.
local socketutil = {
    block_timeout = 60,
    total_timeout = -1,
    TIMEOUT_CODE = "timeout",
    SINK_TIMEOUT_CODE = "sink timeout",
    SSL_HANDSHAKE_CODE = "wantread",
}
function socketutil:set_timeout(block_timeout, total_timeout)
    self.block_timeout = block_timeout or 5
    self.total_timeout = total_timeout or 15
end
function socketutil:reset_timeout()
    self.block_timeout = 60
    self.total_timeout = -1
end
function socketutil.table_sink(t)
    return function(chunk)
        if chunk then t[#t + 1] = chunk end
        return 1
    end, t
end
register("socketutil", socketutil)

register("socket.http", {
    request = function(request)
        local path = request.url:gsub("^%a+://[^/]+", "")
        local method = request.method or "GET"
        local key = method .. " " .. path
        state.requests[#state.requests + 1] = {
            key = key,
            url = request.url,
            body = request.body or request.source,
            headers = request.headers,
            block_timeout = socketutil.block_timeout,
            total_timeout = socketutil.total_timeout,
        }
        -- Keyed by path, or by the whole URL when a test needs to tell two
        -- addresses apart (which is what looking for a server is about).
        local response = state.responses[method .. " " .. request.url]
            or state.responses[key]
        if not response then
            return nil, "connection refused"
        end
        if response.err then
            return nil, response.err
        end
        request.sink(response.body or "")
        return 1, response.code, { ["content-type"] = "application/json" }, "HTTP/1.1"
    end,
})

return true
