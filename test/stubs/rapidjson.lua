-- Minimal JSON encode/decode standing in for KOReader's rapidjson, so the
-- plugin modules can be exercised outside KOReader. Test scaffolding only.
local rapidjson = {}

local function encodeValue(value, out)
    local kind = type(value)
    if kind == "string" then
        out[#out + 1] = '"' .. value:gsub('[%c"\\]', function(c)
            if c == '"' then return '\\"' end
            if c == "\\" then return "\\\\" end
            if c == "\n" then return "\\n" end
            return string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif kind == "number" or kind == "boolean" then
        out[#out + 1] = tostring(value)
    elseif kind == "table" then
        if #value > 0 then
            out[#out + 1] = "["
            for i, item in ipairs(value) do
                if i > 1 then out[#out + 1] = "," end
                encodeValue(item, out)
            end
            out[#out + 1] = "]"
        else
            out[#out + 1] = "{"
            local first = true
            for key, item in pairs(value) do
                if not first then out[#out + 1] = "," end
                first = false
                encodeValue(tostring(key), out)
                out[#out + 1] = ":"
                encodeValue(item, out)
            end
            out[#out + 1] = "}"
        end
    else
        error("cannot encode " .. kind)
    end
end

function rapidjson.encode(value)
    local out = {}
    encodeValue(value, out)
    return table.concat(out)
end

local parseValue

local function skipSpace(str, pos)
    local _, stop = str:find("^[ \t\r\n]*", pos)
    return stop + 1
end

local function parseString(str, pos)
    local out, i = {}, pos + 1
    while i <= #str do
        local char = str:sub(i, i)
        if char == '"' then
            return table.concat(out), i + 1
        elseif char == "\\" then
            local escaped = str:sub(i + 1, i + 1)
            local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
            if escaped == "u" then
                out[#out + 1] = "?"
                i = i + 6
            else
                out[#out + 1] = map[escaped] or escaped
                i = i + 2
            end
        else
            out[#out + 1] = char
            i = i + 1
        end
    end
    error("unterminated string")
end

parseValue = function(str, pos)
    pos = skipSpace(str, pos)
    local char = str:sub(pos, pos)
    if char == '"' then
        return parseString(str, pos)
    elseif char == "{" then
        local object = {}
        pos = skipSpace(str, pos + 1)
        if str:sub(pos, pos) == "}" then return object, pos + 1 end
        while true do
            local key, value
            key, pos = parseString(str, skipSpace(str, pos))
            pos = skipSpace(str, pos)
            assert(str:sub(pos, pos) == ":", "expected :")
            value, pos = parseValue(str, pos + 1)
            object[key] = value
            pos = skipSpace(str, pos)
            local delimiter = str:sub(pos, pos)
            pos = pos + 1
            if delimiter == "}" then return object, pos end
            assert(delimiter == ",", "expected , or }")
        end
    elseif char == "[" then
        local array = {}
        pos = skipSpace(str, pos + 1)
        if str:sub(pos, pos) == "]" then return array, pos + 1 end
        while true do
            local value
            value, pos = parseValue(str, pos)
            array[#array + 1] = value
            pos = skipSpace(str, pos)
            local delimiter = str:sub(pos, pos)
            pos = pos + 1
            if delimiter == "]" then return array, pos end
            assert(delimiter == ",", "expected , or ]")
        end
    elseif str:find("^true", pos) then
        return true, pos + 4
    elseif str:find("^false", pos) then
        return false, pos + 5
    elseif str:find("^null", pos) then
        return nil, pos + 4
    end
    local number = str:match("^%-?%d+%.?%d*[eE]?[-+]?%d*", pos)
    if number then
        return tonumber(number), pos + #number
    end
    error("unexpected character at " .. pos .. ": " .. char)
end

function rapidjson.decode(str)
    if type(str) ~= "string" then
        error("not a string")
    end
    local ok, value = pcall(parseValue, str, 1)
    if not ok then
        return nil, value
    end
    return value
end

return rapidjson
