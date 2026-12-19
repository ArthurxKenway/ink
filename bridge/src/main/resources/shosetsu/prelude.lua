-- The API Shosetsu novel extensions expect, written for ink-bridge from Shosetsu's
-- documented extension interface (no Shosetsu code is copied here). The HTTP,
-- HTML and library-loading primitives come from Kotlin (ShosetsuRuntime.kt);
-- everything else is plain Lua.

unpack = unpack or table.unpack

-- Keys of the data table passed to listings and search.
QUERY = 0
PAGE = 1

-- Kinds of URL passed to shrinkURL / expandURL.
KEY_CHAPTER_URL = 1
KEY_NOVEL_URL = 2

ChapterType = { STRING = 0, HTML = 1, EPUB = 2, PDF = 3, MARKDOWN = 4 }

NovelStatus = setmetatable(
    { PUBLISHING = 0, COMPLETED = 1, PAUSED = 2, UNKNOWN = 3 },
    { __call = function(_, n) return n end }
)

-- Novel, NovelInfo and NovelChapter: tables that also answer setX / getX calls.
local recordMeta = {
    __index = function(_, k)
        if type(k) ~= "string" or #k < 4 then return nil end
        local prefix, rest = k:sub(1, 3), k:sub(4)
        if prefix ~= "set" and prefix ~= "get" then return nil end
        local field = rest:sub(1, 1):lower() .. rest:sub(2)
        if prefix == "set" then
            return function(self, v) rawset(self, field, v) end
        end
        return function(self) return rawget(self, field) end
    end,
}

local function recordType(kind)
    return setmetatable({}, {
        __call = function(_, init)
            local o = {}
            if type(init) == "table" then
                for k, v in pairs(init) do o[k] = v end
            end
            o.__ink_kind = kind
            return setmetatable(o, recordMeta)
        end,
    })
end

Novel = recordType("Novel")
NovelInfo = recordType("NovelInfo")
NovelChapter = recordType("NovelChapter")

function Listing(name, increments, fn)
    if type(increments) == "function" then
        fn, increments = increments, false
    end
    return { __ink_kind = "Listing", name = name, increments = increments and true or false, fn = fn }
end

-- Filters. Values reach listings and search keyed by the filter's id.
local function newFilter(type_, id, name, extra)
    local f = { __ink_kind = "Filter", type = type_, id = id, name = name }
    if extra then for k, v in pairs(extra) do f[k] = v end end
    return f
end

function TextFilter(id, name) return newFilter("Text", id, name) end
function SwitchFilter(id, name) return newFilter("Switch", id, name) end
function CheckboxFilter(id, name) return newFilter("CheckBox", id, name) end
function TriStateFilter(id, name) return newFilter("TriState", id, name) end
function DropdownFilter(id, name, choices) return newFilter("Select", id, name, { choices = choices }) end
function RadioGroupFilter(id, name, choices) return newFilter("Select", id, name, { choices = choices }) end
function FilterList(name, filters) return newFilter("Group", nil, name, { filters = filters }) end
function FilterGroup(name, filters) return newFilter("Group", nil, name, { filters = filters }) end
function SeparatorFilter() return newFilter("Separator", nil, "") end
function HeaderFilter(name) return newFilter("Header", nil, name) end
-- Some extensions name these differently.
CheckBoxFilter = CheckboxFilter
TriFilter = TriStateFilter

-- List helpers. Lists may be Lua tables or Java lists (jsoup Elements and the like).
local toTable = _ink_toTable

function AsList(list) return toTable(list) end

function map(list, f)
    local src, out = toTable(list), {}
    for i = 1, #src do
        local v = f(src[i], i)
        if v ~= nil then out[#out + 1] = v end
    end
    return out
end
mapNotNil = map

function filter(list, f)
    local src, out = toTable(list), {}
    for i = 1, #src do
        if f(src[i], i) then out[#out + 1] = src[i] end
    end
    return out
end

function first(list, f)
    local src = toTable(list)
    for i = 1, #src do
        if f == nil or f(src[i], i) then return src[i] end
    end
    return nil
end

function flatten(list)
    local out = {}
    for _, inner in ipairs(toTable(list)) do
        for _, v in ipairs(toTable(inner)) do out[#out + 1] = v end
    end
    return out
end

function map2flat(list, f1, f2)
    local out = {}
    for _, v in ipairs(toTable(list)) do
        for _, w in ipairs(toTable(f1(v))) do
            local r = f2(w)
            if r ~= nil then out[#out + 1] = r end
        end
    end
    return out
end

function contains(list, value)
    for _, v in ipairs(toTable(list)) do
        if v == value then return true end
    end
    return false
end

-- pipeline(x)(f, g, h) == h(g(f(x)))
function pipeline(obj)
    return function(...)
        local v = obj
        for _, f in ipairs({ ... }) do v = f(v) end
        return v
    end
end

-- A query string from a table of keys and values.
function qs(t)
    local parts = {}
    for k, v in pairs(t) do
        parts[#parts + 1] = _ink_urlEncode(tostring(k)) .. "=" .. _ink_urlEncode(tostring(v))
    end
    return table.concat(parts, "&")
end

function Log(...)
    local parts = {}
    for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
    _ink_log(table.concat(parts, " "))
end
print = Log
