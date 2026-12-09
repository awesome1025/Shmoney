-- Shmoney: drop data. Counts what each mob (and each herb, ore or fishing node) drops, so farms in
-- new zones can be worked out from real play. It runs whether or not a session is going, stays on
-- your PC, and is only shared if you export it (/shmoney export) and send the code.
-- Holds mob and item ids, counts and rough map spots. No character, realm or account names.
local _, ns = ...
local D = {}
ns.Drops = D

local MAX_SPOTS = 24 -- map cells kept per mob (enough to see where its camps are)
local killed, looted, gathered = {}, {}, {} -- guids already counted this login

-- "Creature-0-4372-0-17-6559-0000ABCD" -> "Creature", 6559
function D.ParseGUID(guid)
    if type(guid) ~= "string" or not ns.Open(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if not kind then return nil end
    return kind, tonumber(id)
end

local function newId()
    local r = math.random and math.random(0, 0x7fffffff) or 0
    return string.format("%08x%06x", r, (time and time() or 0) % 0x1000000)
end

function D.DB()
    local d = ns.db.drops
    if type(d) ~= "table" or d.v ~= 1 then
        d = { v = 1, id = newId(), since = time and time() or 0, npc = {}, obj = {} }
        ns.db.drops = d
    end
    return d
end

local function entry(tbl, id)
    local e = tbl[id]
    if not e then e = { k = 0, l = 0, c = 0, i = {}, p = {}, m = {}, g = {} }; tbl[id] = e end
    return e
end

-- Where the player is: map id, and a 2% map cell ("x:y") when the map has coordinates.
local function where()
    if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local map = C_Map.GetBestMapForUnit("player")
    if not map then return nil end
    local cell
    local pos = C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    if pos and pos.GetXY then
        local x, y = pos:GetXY()
        if x and y and (x > 0 or y > 0) then cell = map .. ":" .. math.floor(x * 50) .. ":" .. math.floor(y * 50) end
    end
    return map, cell
end

local function place(e)
    local map, cell = where()
    if map then e.m[map] = (e.m[map] or 0) + 1 end
    if cell then
        if e.g[cell] then e.g[cell] = e.g[cell] + 1
        else
            local n = 0
            for _ in pairs(e.g) do n = n + 1 end
            if n < MAX_SPOTS then e.g[cell] = 1 end
        end
    end
end

-- Mob names by NPC id, learned from targets, nameplates and tooltips whenever the game shows them. In dungeons
-- the game often hides a corpse's name at loot time but not its id: this names the loot feed's lines.
D.NAMES_MAX = 3000
function D.Learn(guid, name)
    name = ns.Open(name)
    if type(name) ~= "string" or name == "" then return end
    local kind, id = D.ParseGUID(guid)
    if kind ~= "Creature" or not ns.db then return end
    local t = ns.db.npcNames
    if type(t) ~= "table" then t = { n = 0 }; ns.db.npcNames = t end
    if t[id] == name then return end
    if not t[id] then
        if (t.n or 0) >= D.NAMES_MAX then return end
        t.n = (t.n or 0) + 1
    end
    t[id] = name
end
function D.NameOf(guid)
    local kind, id = D.ParseGUID(guid)
    if kind ~= "Creature" then return nil end
    local t = ns.db and ns.db.npcNames
    local e = ns.db and ns.db.drops and ns.db.drops.npc and ns.db.drops.npc[id]
    return (type(t) == "table" and t[id]) or (e and e.n) or nil
end

-- A mob you killed (or looted) died. Each one counts once.
function D.Kill(guid, name)
    name = ns.Open(name)
    local kind, id = D.ParseGUID(guid)
    if kind ~= "Creature" or killed[guid] then return end
    killed[guid] = true
    local e = entry(D.DB().npc, id)
    e.k = e.k + 1
    if name and name ~= "" then e.n = name; D.Learn(guid, name) end
    place(e)
end

-- "12 Gold\n3 Silver\n4 Copper" (the coin slot's text) -> copper
function D.ParseCoinText(text)
    if type(text) ~= "string" then return 0 end
    local g = tonumber(text:match("(%d+)%s*[Gg]old")) or 0
    local s = tonumber(text:match("(%d+)%s*[Ss]ilver")) or 0
    local c = tonumber(text:match("(%d+)%s*[Cc]opper")) or 0
    return g * 10000 + s * 100 + c
end

-- The loot window is open. kind = "mob", "skin", "herb", "ore" or "fish" (what Session worked out).
-- Every slot says which corpse or node it came from, so AoE loot is split correctly.
-- Items left on the corpse still count: they dropped.
function D.OnLootOpened(kind)
    if not (GetNumLootItems and GetLootSourceInfo) then return end
    local per = {} -- guid -> { items = {id = qty}, coin = copper }
    for slot = 1, GetNumLootItems() do
        local link = ns.UnitQ(GetLootSlotLink, slot)
        local id = link and ns.ParseItemID(link)
        local isCoin = ns.UnitQ(GetLootSlotType, slot) == 2
        local src = { GetLootSourceInfo(slot) }
        for i = 1, #src do if not ns.Open(src[i]) then src = {}; break end end -- hidden in instances: skip the slot
        local coinText
        if isCoin and GetLootSlotInfo then local ok, _, t = pcall(GetLootSlotInfo, slot); coinText = ok and ns.Open(t) or nil end
        for i = 1, #src, 2 do
            local guid, qty = src[i], tonumber(src[i + 1]) or 1
            if type(guid) == "string" then
                local p = per[guid] or { items = {}, coin = 0 }
                per[guid] = p
                if isCoin then
                    -- one source: the slot text is that corpse's coin; several: WoW gives each one's copper
                    p.coin = p.coin + ((#src > 2) and qty or D.ParseCoinText(coinText))
                elseif id then
                    p.items[id] = (p.items[id] or 0) + qty
                end
            end
        end
    end
    local d = D.DB()
    for guid, p in pairs(per) do
        local gk, id = D.ParseGUID(guid)
        if gk == "Creature" and kind == "skin" then
            if not gathered[guid] then
                gathered[guid] = true
                local e = entry(d.npc, id)
                e.s = (e.s or 0) + 1
                e.si = e.si or {}
                for item, q in pairs(p.items) do e.si[item] = (e.si[item] or 0) + q end
            end
        elseif gk == "Creature" then
            if not looted[guid] then
                looted[guid] = true
                D.Kill(guid)
                local e = entry(d.npc, id)
                e.l = e.l + 1
                e.c = e.c + p.coin
                for item, q in pairs(p.items) do
                    e.i[item] = (e.i[item] or 0) + q
                    e.p[item] = (e.p[item] or 0) + 1
                end
            end
        elseif gk == "GameObject" and not gathered[guid] then
            gathered[guid] = true
            local e = entry(d.obj, id)
            e.t = kind
            e.l = e.l + 1
            for item, q in pairs(p.items) do
                e.i[item] = (e.i[item] or 0) + q
                e.p[item] = (e.p[item] or 0) + 1
            end
            place(e)
        end
    end
end

function D.Stats()
    local d = ns.db.drops
    local mobs, corpses = 0, 0
    if type(d) == "table" and d.npc then
        for _, e in pairs(d.npc) do mobs = mobs + 1; corpses = corpses + (e.l or 0) end
    end
    return mobs, corpses
end

-- The whole table as one code. Each install has a random id, so sending it again replaces the
-- earlier one instead of counting it twice.
function D.Code()
    local d = D.DB()
    if not next(d.npc) and not next(d.obj) and not (ns.db.routes and next(ns.db.routes)) then return nil end
    local legacy = ns.db.settings and ns.db.settings.legacy
    local payload = { v = 1, addon = ns.VERSION, id = d.id, since = d.since, at = time and time() or 0,
        legacy = legacy, npc = d.npc, obj = d.obj, routes = ns.db.routes } -- routes: map coordinates only
    return "SHD1:" .. ns.Export.Base64(ns.Export.JSON(payload))
end
