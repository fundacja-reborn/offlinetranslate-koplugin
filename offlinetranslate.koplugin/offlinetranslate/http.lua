--[[--
HTTP plumbing shared by the providers.

Wraps LuaSocket the way KOReader does it (`socketutil` for timeouts, an `ltn12`
sink for the body) and normalizes the two failures that happen before there is
any answer to look at: nothing listening (`unreachable`) and nothing arriving in
time (`timeout`). Status codes are deliberately left alone - only a provider
knows what a given code means on its own endpoint.

LuaSocket is pulled in inside the call instead of at the top of the file, so a
reader that never translates anything does not pay for loading it. That is what
KOReader itself does in `frontend/ui/translator.lua`.

@module offlinetranslate.http
--]]--

local logger = require("logger")

local Http = {}

--- Builds a request URL out of a configured endpoint and a fixed path.
-- The endpoint is typed by the user, so it may or may not end with a slash.
-- @string endpoint e.g. `http://127.0.0.1:8787/`
-- @string path e.g. `/translate`
-- @treturn string
function Http.join(endpoint, path)
    -- The parentheses drop gsub's second return value (the substitution count),
    -- which would otherwise travel on as an extra argument.
    return (endpoint:gsub("/+$", "")) .. path
end

--- Normalized code for a status the provider itself does not recognize.
-- @int code HTTP status
-- @treturn string error code
function Http.errorForStatus(code)
    if code >= 500 then
        return "server_error"
    end
    return "bad_response"
end

--- Performs a request and hands back the raw answer.
--
-- @tparam table opts url, method, headers, body, block_timeout, total_timeout
-- @treturn table|nil `{code = number, body = string}`, nil when no answer came
-- @treturn string|nil `unreachable` or `timeout`
function Http.request(opts)
    local socket = require("socket")
    local socketutil = require("socketutil")
    local http = require("socket.http")
    local ltn12 = require("ltn12")

    local sink = {}
    -- Order matters: table_sink captures the total timeout when it is built.
    socketutil:set_timeout(opts.block_timeout, opts.total_timeout)
    local code, headers, status = socket.skip(1, http.request{
        url = opts.url,
        method = opts.method or "GET",
        headers = opts.headers,
        source = opts.body and ltn12.source.string(opts.body) or nil,
        sink = socketutil.table_sink(sink),
    })
    socketutil:reset_timeout()

    if headers == nil then
        -- Nothing was answered at all, so `code` carries LuaSocket's error
        -- string instead of a status. The distinction between the two codes
        -- below matters: `unreachable` is what triggers looking for a server
        -- elsewhere, while a timeout means we did find one.
        local reason = tostring(status or code or "unknown")
        logger.dbg("offlinetranslate: request to", opts.url, "failed:", reason)
        if reason == socketutil.TIMEOUT_CODE
                or reason == socketutil.SINK_TIMEOUT_CODE
                or reason == socketutil.SSL_HANDSHAKE_CODE then
            return nil, "timeout"
        end
        return nil, "unreachable"
    end

    return { code = code, body = table.concat(sink) }
end

--- @treturn table|nil decoded JSON, nil when the body is not a JSON structure
local function decodeJson(body)
    if body == "" then
        return nil
    end
    local rapidjson = require("rapidjson")
    -- rapidjson reports a parse error by returning nil and a message, but it
    -- raises on some inputs; pcall covers both.
    local ok, decoded = pcall(rapidjson.decode, body)
    if ok and type(decoded) == "table" then
        return decoded
    end
    return nil
end

--- Same as `Http.request`, with a JSON body sent and a JSON answer decoded.
--
-- The decoded body is returned whatever the status is: a provider needs to read
-- the payload of a 409 or a 503 just as much as that of a 200.
--
-- @tparam table opts url, method, json (table to send), block_timeout, total_timeout
-- @treturn table|nil `{code = number, body = string, json = table|nil}`
-- @treturn string|nil normalized error code
function Http.requestJson(opts)
    local body, headers
    if opts.json ~= nil then
        local rapidjson = require("rapidjson")
        -- Text out of a book can be anything; rapidjson raises rather than
        -- encode invalid UTF-8. Callers sanitize, this is the backstop.
        local ok, encoded = pcall(rapidjson.encode, opts.json)
        if not ok then
            logger.warn("offlinetranslate: cannot encode request body:", encoded)
            return nil, "bad_response"
        end
        body = encoded
        headers = {
            -- The charset is spelled out even though JSON is always UTF-8 and
            -- RFC 8259 gives the parameter no meaning. Servers built on
            -- NanoHTTPD - which is what a translation app on Android is likely
            -- to be - decode the body as US-ASCII when the request does not say
            -- otherwise, and every non-ASCII byte becomes U+FFFD before the
            -- JSON is even parsed. That turns a Polish sentence into a row of
            -- replacement characters, and the model dutifully translates what
            -- is left. Saying "utf-8" costs nothing and is what those servers
            -- look for.
            ["Content-Type"] = "application/json; charset=utf-8",
            -- Explicit, because a body without it goes out chunked, and the
            -- small servers we talk to are not required to handle that.
            ["Content-Length"] = tostring(#body),
            ["Accept"] = "application/json",
        }
    end

    local response, err = Http.request{
        url = opts.url,
        method = opts.method,
        headers = headers,
        body = body,
        block_timeout = opts.block_timeout,
        total_timeout = opts.total_timeout,
    }
    if not response then
        return nil, err
    end

    response.json = decodeJson(response.body)
    return response
end

return Http
