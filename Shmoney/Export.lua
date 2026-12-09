-- Shmoney: session export codes. A code holds only what's needed to improve farm data:
-- farm, class/spec/level, active time, kill counts per mob, looted item counts, coin, gathers and
-- runs. No character, realm or account names. Format: "SHM1:" + base64(JSON).
local _, ns = ...
local E = {}
ns.Export = E

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function E.Base64(s)
    local out, floor = {}, math.floor
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local c1 = floor(n / 262144) % 64
        local c2 = floor(n / 4096) % 64
        local c3 = floor(n / 64) % 64
        local c4 = n % 64
        out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
            .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
    end
    return table.concat(out)
end

function E.Unbase64(s)
    local map = {}
    for i = 1, 64 do map[B64:sub(i, i)] = i - 1 end
    s = s:gsub("[^%w%+/=]", "")
    local out, floor = {}, math.floor
    for i = 1, #s, 4 do
        local q = { s:byte(i, i + 3) }
        local v, pad = 0, 0
        for k = 1, 4 do
            local ch = q[k] and string.char(q[k]) or "="
            if ch == "=" then pad = pad + 1; v = v * 64 else v = v * 64 + (map[ch] or 0) end
        end
        local b1, b2, b3 = floor(v / 65536) % 256, floor(v / 256) % 256, v % 256
        out[#out + 1] = string.char(b1)
        if pad < 2 then out[#out + 1] = string.char(b2) end
        if pad < 1 then out[#out + 1] = string.char(b3) end
    end
    return table.concat(out)
end

-- Minimal JSON writer for numbers, strings, booleans and tables (arrays or string-keyed maps).
local function json(v)
    local t = type(v)
    if t == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return string.format("%.3f", v)
    elseif t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
    elseif t == "boolean" then return v and "true" or "false"
    elseif t == "table" then
        local parts, isArr = {}, (#v > 0)
        if isArr then
            for _, x in ipairs(v) do parts[#parts + 1] = json(x) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local x = v[k]; if x == nil then x = v[tonumber(k)] end
            parts[#parts + 1] = json(k) .. ":" .. json(x)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "null"
end
E.JSON = json

function E.Payload(rec)
    return {
        v = 1, addon = rec.version or ns.VERSION, farm = rec.farm, type = rec.farmType,
        class = rec.class, spec = rec.spec, points = rec.points, level = rec.level,
        day = math.floor((rec.start or 0) / 86400), secs = rec.active, kills = rec.kills, mobs = rec.mobs,
        items = rec.items, by = rec.itemsBy, coin = rec.coin, gathers = rec.gathers, runs = rec.runs, zones = rec.zones,
        legacy = rec.legacy, layers = rec.layers, lure = rec.lure,
        instance = rec.instance, group = rec.group, -- dungeon/raid sessions: which instance, how big a group
        seen = rec.seen, -- new items: name, quality, vendor and AH price as the game showed them
    }
end

function E.Encode(rec)
    return "SHM1:" .. E.Base64(json(E.Payload(rec)))
end

-- Codes for sessions not exported yet (or all). Marks them exported.
function E.Collect(all)
    local codes = {}
    for _, r in ipairs(ns.db.sessions) do
        if all or not r.exported then
            r.code = r.code or E.Encode(r)
            codes[#codes + 1] = r.code
            r.exported = true
        end
    end
    return codes
end
