-- Shmoney: farm session tracking. Counts your kills (dead target you tagged, corpses you loot),
-- looted items and coin (loot chat), gathers/casts (your spellcasts) and dungeon runs.
-- Time only runs while the session is active and you're not paused or AFK.
local _, ns = ...
local S = {}
ns.Session = S

S.current = nil         -- the running session record (also saved as ShmoneyCharDB.active)
local counted = {}      -- [guid] = true once its kill was counted
local lastGather = { kind = nil, t = 0 }
local lootSource = "mob"

-- ------------------------------------------------------------------ pure helpers (tested)

-- "You receive loot: %s." -> "^You receive loot: (.+)%.$"
function S.PatternFromFormat(fmt)
    if not fmt then return nil end
    local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. p .. "$"
end

local LOOT_PATTERNS
local function lootPatterns()
    if LOOT_PATTERNS then return LOOT_PATTERNS end
    LOOT_PATTERNS = {}
    local multi = S.PatternFromFormat(LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.")
    local single = S.PatternFromFormat(LOOT_ITEM_SELF or "You receive loot: %s.")
    LOOT_PATTERNS[1] = { multi, true }
    LOOT_PATTERNS[2] = { single, false }
    return LOOT_PATTERNS
end

-- Returns itemID, count for your own loot messages, else nil.
function S.ParseLoot(msg)
    if type(msg) ~= "string" then return nil end
    for _, pc in ipairs(lootPatterns()) do
        local a, b = msg:match(pc[1])
        if a then
            local id = tonumber(a:match("item:(%d+)"))
            if id then return id, pc[2] and (tonumber(b) or 1) or 1 end
        end
    end
    return nil
end

-- "You loot 1 Gold, 2 Silver, 3 Copper" / "Your share of the loot is 5 Silver." -> copper
function S.ParseMoney(msg)
    if type(msg) ~= "string" then return 0 end
    local function amount(fmt, fallback)
        local p = (fmt or fallback):gsub("%%d", "(%%d+)")
        return tonumber(msg:match(p)) or 0
    end
    return amount(GOLD_AMOUNT, "%d Gold") * 10000 + amount(SILVER_AMOUNT, "%d Silver") * 100 + amount(COPPER_AMOUNT, "%d Copper")
end

-- Gathering spell names (localized at runtime from known spell IDs; English fallback).
local GATHER_IDS = { herb = 2366, ore = 2575, skin = 8613, fish = 7620 }
local GATHER_NAMES
function S.GatherKind(spellName)
    if not GATHER_NAMES then
        GATHER_NAMES = { ["Herb Gathering"] = "herb", ["Mining"] = "ore", ["Skinning"] = "skin", ["Fishing"] = "fish" }
        for kind, id in pairs(GATHER_IDS) do
            local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)) or (GetSpellInfo and GetSpellInfo(id))
            if name then GATHER_NAMES[name] = kind end
        end
    end
    return spellName and GATHER_NAMES[spellName] or nil
end

-- ------------------------------------------------------------------ session lifecycle

local function now() return time() end

function S.New(farm)
    local spec = ns.Spec.Current()
    return {
        farm = farm and farm.id or "custom", farmName = farm and farm.name or "Custom farm", farmType = farm and farm.type or "mob",
        start = now(), active = 0, paused = false, waiting = true, -- clock starts on the first kill, loot, gather or dungeon entry
        class = spec.class, spec = spec.spec, points = spec.points, level = spec.level,
        kills = 0, mobs = {}, items = {}, itemsBy = { mob = {}, skin = {}, herb = {}, ore = {}, fish = {} },
        coin = 0, gathers = { skin = 0, herb = 0, ore = 0, fish = 0 }, runs = 0, zones = {},
        version = ns.VERSION, char = UnitName and UnitName("player") or nil, -- for the guild board (never exported)
        legacy = ns.ShallowCopy(ns.db.settings.legacy or {}), layers = ns.Legacy and ns.Legacy.Layers() or 1,
        lure = true,
    }
end

function S.Start(farm)
    if S.current then S.Stop() end
    S.current = S.New(farm)
    ns.charDB.active = S.current
    counted = {}
    if S.current.farmType == "dungeon" and IsInInstance and IsInInstance() then S.current.runs = 1; S.current.waiting = false end
    ns.Print("started " .. S.current.farmName .. ". The clock starts with your first kill, loot or gather.")
    if farm and ns.Map and (farm.spots or farm.x) then ns.Safe("map", ns.Map.SetFarm, farm) end
    if ns.HUD then ns.HUD.Show() end
    ns.Refresh()
end

-- Throw away the current numbers and start the same farm again (waiting for the first kill).
function S.Reset()
    local rec = S.current
    if not rec then return end
    local farm = ns.FindFarm(rec.farm)
    S.current, ns.charDB.active = nil, nil
    S.Start(farm)
end

-- Something that earns happened: the clock runs (and an AFK stop is over).
local function begin(rec)
    if rec.waiting then rec.waiting = false end
    rec.afk = nil
    rec.lastEarn = rec.active
end
S.Begin = begin

-- The dungeon or raid you're in: { id, name, kind = "party"|"raid", max } or nil in the open world.
function S.InstanceTag()
    if not (IsInInstance and GetInstanceInfo) then return nil end
    local inInst, kind = IsInInstance()
    if not inInst or (kind ~= "party" and kind ~= "raid") then return nil end
    local name, _, _, _, maxPlayers, _, _, instanceID = GetInstanceInfo()
    if not (name and instanceID) then return nil end
    return { id = instanceID, name = name, kind = kind, max = maxPlayers }
end

-- Auto-start (like Yield): with no session running, the first kill, loot, coin or gather starts one.
-- Inside a dungeon or raid it's that instance's session ("instance:<id>"), so new raids and 5-mans get
-- measured gold per hour from everyone's sessions before anyone has written a farm for them.
local AUTO_LABEL = { fish = "Fishing", herb = "Herbalism", ore = "Mining", skin = "Skinning", mob = "Farming" }
function S.AutoStart(kind)
    if S.current then return S.current end
    if not ns.db or ns.db.settings.autoStart == false then return nil end
    local rec = S.New(nil)
    local zone = (GetRealZoneText and GetRealZoneText()) or ""
    rec.farmName = (AUTO_LABEL[kind] or "Farming") .. (zone ~= "" and (" in " .. zone) or "")
    rec.farmType = (kind == "fish" or kind == "herb" or kind == "ore") and kind or "mob"
    rec.auto = true
    local inst = S.InstanceTag()
    if inst then
        rec.instance, rec.farmType, rec.runs = inst, "mob", 1
        rec.farm = "instance:" .. inst.id
        rec.farmName = inst.name .. (inst.kind == "raid" and " (raid)" or " (5-man)")
        rec.group = GetNumGroupMembers and math.max(1, GetNumGroupMembers()) or 1
    end
    S.current, ns.charDB.active, counted = rec, rec, {}
    ns.Print("tracking " .. rec.farmName .. " (started automatically). Stop saves it. /shmoney autostart off turns this off.")
    if ns.HUD then ns.HUD.Show() end
    ns.Refresh()
    return rec
end

-- ------------------------------------------------------------------ which farm is this?
-- An auto-started session doesn't know its farm. Each kill and loot scores the farms in your zone: a farm's
-- main mob counts most (3), its second mob 2, others 1; loot counts by how big a share of that farm's haul the
-- item is; a herb or ore gather picks that zone's route at once. The leader (3+ points) becomes the session's
-- farm, so the expected rate, history and shared codes are right. It can still switch in the first 15 minutes
-- if another farm clearly pulls ahead; after that it stays put.
S.DETECT_MIN, S.DETECT_LOCK = 3, 900
local DETECT_TYPES = { mob = { mob = true, dungeon = true }, dungeon = { mob = true, dungeon = true },
    fish = { fish = true }, herb = { herb = true }, ore = { ore = true } }

function S.DetectFarm(rec, mobName, itemID, n)
    if not (rec and rec.auto) or (rec.active or 0) > S.DETECT_LOCK then return end
    local zone = (GetRealZoneText and GetRealZoneText()) or ""
    local types = DETECT_TYPES[rec.farmType] or DETECT_TYPES.mob
    rec.detect = rec.detect or {}
    local score = rec.detect
    for _, f in ipairs(ns.Farms()) do
        if f.zone == zone and types[f.type] then
            local add = 0
            if (f.type == "herb" or f.type == "ore") and not mobName and not itemID then add = S.DETECT_MIN end
            if mobName and f.mobs then
                for i, m in ipairs(f.mobs) do
                    if m == mobName then add = add + (i == 1 and 3 or i == 2 and 2 or 1); break end
                end
            end
            if itemID and f.items then
                local total, mine = 0, 0
                for _, it in ipairs(f.items) do
                    if it[3] == 0 then total = total + it[2]; if it[1] == itemID then mine = it[2] end end
                end
                if mine > 0 and total > 0 then add = add + 2 * (mine / total) * math.min(n or 1, 5) end
            end
            if add > 0 then score[f.id] = (score[f.id] or 0) + add end
        end
    end
    local best, bestScore = nil, 0
    for id, v in pairs(score) do if v > bestScore or (v == bestScore and best and id < best) then best, bestScore = id, v end end
    if not best or bestScore < S.DETECT_MIN or best == rec.farm then return end
    -- already on a farm: only switch when the new one is clearly ahead
    if rec.farm ~= "custom" and (score[rec.farm] or 0) * 1.5 > bestScore then return end
    local f = ns.FindFarm(best)
    if not f then return end
    rec.farm, rec.farmName, rec.farmType = f.id, f.name, f.type
    if ns.Map and not ns.Map.Farm() and (f.spots or f.x) then ns.Safe("map", ns.Map.SetFarm, f) end
    if f.type == "dungeon" and (rec.runs or 0) == 0 and IsInInstance and IsInInstance() then rec.runs = 1 end
    ns.Print("looks like you're farming " .. f.name .. " - tracking it as that farm.")
    ns.Refresh()
end

-- Two kinds of stop:
--   paused (the Pause button): stays paused until you press Resume. Nothing counts meanwhile.
--   afk (WoW marked you AFK): the clock stops and gives back the idle minutes before WoW noticed;
--        it carries on by itself when you're back or at your next kill, loot or gather.
-- Pools exist in several zones (Floating Wreckage: Feralas, Stranglethorn, Tanaris, Azshara...), each its own
-- farm. Fishing one in another zone moves the session to that zone's farm so its numbers land in the right place.
function S.FollowPoolZone(rec)
    local f = rec and ns.FindFarm(rec.farm)
    if not (f and f.pool) then return end
    local zone = (GetRealZoneText and GetRealZoneText()) or ""
    if zone == "" or zone == f.zone then return end
    for _, g in ipairs(ns.Farms()) do
        if g.pool == f.pool and g.zone == zone then
            rec.farm, rec.farmName = g.id, g.name
            ns.Print("you're fishing in " .. zone .. " - tracking it as " .. g.name .. ".")
            ns.Refresh()
            return
        end
    end
end

function S.TogglePause()
    if not S.current then return end
    S.current.paused = not S.current.paused
    S.current.afk = nil
    ns.Print(S.current.paused and "paused - press Resume (or /shmoney pause) to carry on" or "resumed")
    ns.Refresh()
end

S.AFK_REWIND = 300 -- WoW marks you AFK after 5 idle minutes; those minutes come off the clock
function S.CheckAFK(rec, isAFK)
    if not rec or rec.paused or rec.waiting then return end
    if isAFK and not rec.afk then
        rec.afk = true
        local idle = rec.active - (rec.lastEarn or rec.active)
        if idle > 0 then rec.active = rec.active - math.min(idle, S.AFK_REWIND) end
        ns.Print("you're AFK - clock stopped (idle time taken off). It carries on when you're back.")
    elseif not isAFK and rec.afk then
        rec.afk = nil
        rec.lastEarn = rec.active
    end -- the tracker redraws every second anyway; a redraw error here must never cost a clock tick
end

-- Snapshot values at stop time so history stays stable even when prices move later.
function S.Finalize(rec)
    rec.stop = now()
    rec.value = S.Value(rec)
    rec.itemValue = rec.value - rec.coin
    return rec
end

function S.Stop(discard)
    local rec = S.current
    if not rec then return end
    S.current, ns.charDB.active = nil, nil
    if discard or rec.active < 60 then
        ns.Print(discard and "session discarded." or "session under a minute - not saved.")
    else
        S.Finalize(rec)
        rec.feed = nil
        local list = ns.db.sessions
        list[#list + 1] = rec
        while #list > (ns.db.settings.maxSessions or 300) do table.remove(list, 1) end
        rec.code = ns.Export.Encode(rec)
        ns.Print(string.format("saved: %s, %s, %s (%s/h), %d %s (%.0f/h).", rec.farmName, ns.FormatDuration(rec.active),
            ns.Coins(rec.value), ns.Coins(S.PerHour(rec.value, rec)), S.Units(rec), S.UnitName(rec), S.PerHour(S.Units(rec), rec)))
        if ns.Guild then ns.Safe("guild", ns.Guild.Broadcast, true) end
    end
    if ns.Map and ns.Map.Farm() and ns.Map.Farm().id == rec.farm then ns.Safe("map", ns.Map.SetFarm, nil) end
    if ns.HUD then ns.HUD.Refresh() end
    ns.Refresh()
end

-- ------------------------------------------------------------------ derived numbers

function S.Value(rec)
    return (rec.coin or 0) + ns.Prices.ValueOf(rec.items)
end

function S.PerHour(x, rec)
    if not rec or (rec.active or 0) < 1 then return 0 end
    return x * 3600 / rec.active
end

-- The "unit" a farm is measured in: kills, nodes, catches or runs.
function S.Units(rec)
    local t = rec.farmType
    if t == "herb" then return rec.gathers.herb
    elseif t == "ore" then return rec.gathers.ore
    elseif t == "fish" then return rec.gathers.fish
    elseif t == "dungeon" then return rec.runs end
    return rec.kills
end
function S.UnitName(rec)
    local t = rec.farmType
    return (t == "herb" or t == "ore") and "nodes" or t == "fish" and "catches" or t == "dungeon" and "runs" or "kills"
end

-- ------------------------------------------------------------------ loot feed
-- One line per loot event (a corpse, an opened box, a catch, a node), newest first, like Yield.
local FEED_MAX, FEED_WINDOW = 40, 2.5
local pending = { name = nil, kind = nil, t = -99, box = nil } -- what the next loot messages belong to

local function gtime() return GetTime and GetTime() or 0 end

local function feedEvent(rec)
    rec.feed = rec.feed or {}
    local e, t = rec.feed[1], gtime()
    if e and e.open and t - e.gt < FEED_WINDOW then return e end
    if e then e.open = nil end
    local p = (t - pending.t < FEED_WINDOW) and pending or nil
    e = { src = p and p.name or "Loot", kind = p and p.kind or "loot", at = now(), gt = t, items = {}, coin = 0, open = true, boxSnap = p and p.box }
    if p then pending.box = nil end
    table.insert(rec.feed, 1, e)
    while #rec.feed > FEED_MAX do table.remove(rec.feed) end
    return e
end
S.FeedEvent = feedEvent

-- A box with known contents (Mithril Bound Trunk, clams...).
function S.IsBox(id) return ns.FARM_CONTENTS and (ns.FARM_CONTENTS[id] or ns.FARM_CONTENTS[tostring(id)]) and true or false end

-- What an item on a feed line is worth: its own price. A box counts as what it sells for (nearly nothing)
-- until you open it - then the opening gets its own line with the real contents, not the average.
function S.FeedItemValue(id) return ns.Prices.Value(id) end

-- Value of one feed line at current prices.
function S.EventValue(e)
    local v = e.coin or 0
    for id, n in pairs(e.items) do v = v + S.FeedItemValue(id) * n end
    return v
end

-- The feed, newest first: { {src, kind, value, items, coin, best = itemID}, ... }
function S.Feed(rec, n)
    local out = {}
    for i, e in ipairs(rec.feed or {}) do
        if i > (n or 10) then break end
        local best, bestV, hasBox = nil, -1, false
        for id, c in pairs(e.items) do
            local v = S.FeedItemValue(id) * c
            if S.IsBox(id) then hasBox = true; v = math.huge end -- the box is the headline of its line
            if v > bestV then best, bestV = id, v end
        end
        out[#out + 1] = { src = e.src, kind = e.kind, value = S.EventValue(e), items = e.items, coin = e.coin, best = best, hasBox = hasBox }
    end
    return out
end

local function containerSnapshot()
    if not (ns.FARM_CONTENTS and GetItemCount) then return nil end
    local snap = {}
    for id in pairs(ns.FARM_CONTENTS) do local n = GetItemCount(id); if n and n > 0 then snap[id] = n end end
    return next(snap) and snap or nil
end

-- After a box's loot window closes: which box went away? Name the feed line after it and stop counting the
-- box itself (its contents replace it, so a fished trunk isn't counted twice).
function S.ResolveBox()
    local rec = S.current
    local e = rec and rec.feed and rec.feed[1]
    if not (e and e.boxSnap) then return end
    for id, before in pairs(e.boxSnap) do
        if (GetItemCount(id) or 0) < before then
            e.src = (GetItemInfo and GetItemInfo(id)) or ns.FARM_ITEM_NAMES[id] or e.src
            e.kind = "box"
            if (rec.items[id] or 0) > 0 then
                rec.items[id] = rec.items[id] - 1
                if rec.items[id] == 0 then rec.items[id] = nil end
            end
            break
        end
    end
    e.boxSnap = nil
end

-- Top items by current value: { {id, count, value}, ... }
function S.TopItems(rec, n)
    local rows = {}
    for id, c in pairs(rec.items) do rows[#rows + 1] = { id = id, count = c, value = ns.Prices.Value(id) * c } end
    table.sort(rows, function(a, b) return a.value > b.value end)
    while #rows > (n or 5) do table.remove(rows) end
    return rows
end

-- ------------------------------------------------------------------ event handlers (called from Core)

local function isNPC(guid) return type(guid) == "string" and (guid:sub(1, 9) == "Creature-" or guid:sub(1, 9) == "Vehicle-0") end

function S.CountKill(rec, guid, name)
    if counted[guid] then return false end
    counted[guid] = true
    begin(rec)
    rec.kills = rec.kills + 1
    if name then rec.mobs[name] = (rec.mobs[name] or 0) + 1; S.DetectFarm(rec, name) end
    local zone = (GetSubZoneText and GetSubZoneText()) or ""
    if zone == "" and GetZoneText then zone = GetZoneText() end
    if zone and zone ~= "" then rec.zones[zone] = (rec.zones[zone] or 0) + 1 end
    return true
end

-- One catch: the session (or a new fishing one) counts it.
local function countCatch()
    local rec = S.current or S.AutoStart("fish")
    if rec and not rec.paused then rec.gathers.fish = rec.gathers.fish + 1; begin(rec); S.FollowPoolZone(rec) end
end

local lootWin = { open = false, t = -99 } -- the loot window being handled (LOOT_READY and LOOT_OPENED both announce it)

function S.OnLoot(msg)
    local id, n = S.ParseLoot(msg)
    if not id then return end
    -- a fished item with no loot window since the cast (some fast-loot setups never show one): still a catch
    if lastGather.kind == "fish" and GetTime() - lastGather.t < 30 and lootWin.t < lastGather.t then
        lastGather.kind, lootSource, pending.name, pending.kind, pending.t = nil, "fish", "Fishing", "fish", gtime()
        countCatch()
    end
    local rec = S.current or S.AutoStart(lootSource)
    if not rec or rec.paused then return end
    begin(rec)
    rec.items[id] = (rec.items[id] or 0) + n
    rec.last = { id = id, n = n }
    local by = rec.itemsBy[lootSource] or rec.itemsBy.mob
    by[id] = (by[id] or 0) + n
    local e = feedEvent(rec)
    e.items[id] = (e.items[id] or 0) + n
    S.DetectFarm(rec, nil, id, n)
end

function S.OnMoney(msg)
    local c = S.ParseMoney(msg)
    if c <= 0 then return end
    local rec = S.current or S.AutoStart("mob")
    if not rec or rec.paused then return end
    if c > 0 then begin(rec); local e = feedEvent(rec); e.coin = e.coin + c end
    rec.coin = rec.coin + c
end

function S.OnSpellSucceeded(spellName)
    local kind = S.GatherKind(spellName)
    if not kind then return end
    lastGather.kind, lastGather.t = kind, GetTime()
    if kind == "fish" then return end -- a cast isn't a catch; the catch counts when its loot opens
    local rec = S.current or S.AutoStart(kind)
    if rec and not rec.paused then
        rec.gathers[kind] = rec.gathers[kind] + 1; begin(rec)
        if kind == "herb" or kind == "ore" then S.DetectFarm(rec) end
    end
end

-- Kills without the combat log (Forever forbids it): your target died and you (or your group) had the tag.
-- Polled from Core a few times a second; each mob counts once.
function S.CheckTarget()
    if not (UnitExists and UnitExists("target") and UnitIsDead and UnitIsDead("target")) then return end
    if (UnitIsPlayer and UnitIsPlayer("target")) or (UnitIsFriend and UnitIsFriend("player", "target")) then return end
    if UnitIsTapDenied and UnitIsTapDenied("target") then return end -- someone else's kill
    local guid = UnitGUID("target")
    if not isNPC(guid) then return end
    ns.Safe("drops", ns.Drops.Kill, guid, UnitName("target"))
    if counted[guid] or (S.current and S.current.paused) then return end
    local rec = S.current or S.AutoStart("mob")
    if rec then S.CountKill(rec, guid, UnitName("target")) end
end

-- Loot window opened: was it a gather (skin/herb/ore/fish) or a corpse?
-- A corpse also counts as a kill (catches AoE kills you never targeted); WoW says which mob each slot came from.
local GATHER_LABEL = { fish = "Fishing", herb = "Herbalism", ore = "Mining", skin = "Skinning" }
S.BOBBER = 35591 -- the Fishing Bobber object: a catch's loot comes from it
-- Is this loot window a catch? WoW says so directly (IsFishingLoot), and every slot comes from the bobber.
-- (A cast can sit in the water for 20+ seconds, so "a fishing cast happened a moment ago" isn't enough.)
function S.IsCatch()
    if IsFishingLoot and IsFishingLoot() then return true end
    local fromCreature = false
    if GetNumLootItems and GetLootSourceInfo then
        for slot = 1, GetNumLootItems() do
            local kind, id = ns.Drops.ParseGUID((GetLootSourceInfo(slot)))
            if kind == "GameObject" and id == S.BOBBER then return true end
            if kind == "Creature" or kind == "Item" then fromCreature = true end
        end
    end
    -- fallback: you cast Fishing in the last 30 seconds and this isn't a corpse or a box
    return lastGather.kind == "fish" and GetTime() - lastGather.t < 30 and not fromCreature
end

function S.OnLootOpened()
    if lootWin.open and GetTime() - lootWin.t < 2 then return end -- same window, already handled
    lootWin.open, lootWin.t = true, GetTime()
    -- a new loot window starts a new feed line
    if S.current and S.current.feed and S.current.feed[1] then S.current.feed[1].open = nil end
    pending.name, pending.kind, pending.t, pending.box = "Loot", "loot", gtime(), nil
    if S.IsCatch() then lastGather.kind, lastGather.t = "fish", GetTime()
    elseif lastGather.kind == "fish" then lastGather.kind = nil end
    if lastGather.kind and GetTime() - lastGather.t < 6 then
        pending.kind = lastGather.kind
        pending.name = GATHER_LABEL[lastGather.kind] or "Gathering"
        if lastGather.kind == "skin" and UnitExists and UnitExists("target") then pending.name = "Skinning: " .. (UnitName("target") or "") end
        lootSource = lastGather.kind
        if lastGather.kind == "fish" then countCatch() end
        lastGather.kind = nil
    else
        lootSource = "mob"
        local rec = S.current
        if not (rec and rec.paused) and GetNumLootItems and GetLootSourceInfo then
            local targetGUID = UnitGUID and UnitGUID("target")
            local corpses, name, fromItem = {}, nil, false
            for slot = 1, GetNumLootItems() do
                local guid = GetLootSourceInfo(slot)
                if isNPC(guid) then
                    rec = rec or S.AutoStart("mob")
                    if rec then S.CountKill(rec, guid, guid == targetGUID and UnitName("target") or nil) end
                    if not corpses[guid] then corpses[guid] = true; corpses.n = (corpses.n or 0) + 1 end
                    if guid == targetGUID then name = UnitName("target") end
                elseif type(guid) == "string" and guid:sub(1, 5) == "Item-" then
                    fromItem = true
                end
            end
            if fromItem then
                pending.kind, pending.name, pending.box = "box", "Opened container", containerSnapshot()
            elseif (corpses.n or 0) > 1 then
                pending.kind, pending.name = "mob", corpses.n .. " corpses"
            elseif (corpses.n or 0) == 1 then
                pending.kind, pending.name = "mob", name or "Corpse"
            end
        end
    end
    ns.Safe("drops", ns.Drops.OnLootOpened, lootSource)
end

function S.OnLootClosed()
    lootWin.open = false
    if C_Timer and C_Timer.After then C_Timer.After(0.6, S.ResolveBox) else S.ResolveBox() end
end

local wasInInstance = false
function S.OnZoneChange()
    local inInst = IsInInstance and IsInInstance() or false
    local rec = S.current
    -- an auto-started session belongs to one place: zoning into an instance ends an open-world (or other
    -- instance's) one, leaving the instance ends the instance's one. The next loot starts the right session.
    if rec and rec.auto and not rec.paused then
        local inst = S.InstanceTag()
        local here = inst and inst.id or nil
        local was = rec.instance and rec.instance.id or nil
        local zoned = (here and here ~= was) or (not here and was)
        if zoned and not (rec.farmType == "dungeon" and here and not was) then S.Stop(); rec = nil end
    end
    if rec and not rec.paused and rec.farmType == "dungeon" and inInst and not wasInInstance then
        rec.runs = rec.runs + 1
        begin(rec)
    end
    wasInInstance = inInst and true or false
end

-- Called every second.
function S.Tick()
    local rec = S.current
    if not rec or rec.paused or rec.waiting then return end
    S.CheckAFK(rec, UnitIsAFK and UnitIsAFK("player") and true or false)
    if rec.afk then return end
    rec.active = rec.active + 1
    if rec.instance and GetNumGroupMembers then rec.group = math.max(rec.group or 1, GetNumGroupMembers()) end
end

-- Restore an unfinished session after /reload or relog.
function S.Restore()
    local a = ns.charDB.active
    if a and a.start then
        S.current = a
        a.afk = nil
        a.waiting = not a.paused -- carries on by itself at your next kill, loot or gather (a manual pause stays)
        if a.feed and a.feed[1] then a.feed[1].open = nil end
        ns.Print("restored your unfinished session (" .. ns.FarmName(a) .. ") - it carries on at your next kill or loot.")
    end
end

-- Your own stats per farm: { [farmID] = { n, secs, value, units, kills } }
function S.PersonalStats()
    local out = {}
    for _, r in ipairs(ns.db.sessions) do
        local o = out[r.farm] or { n = 0, secs = 0, value = 0, units = 0, kills = 0 }
        o.n = o.n + 1; o.secs = o.secs + (r.active or 0); o.value = o.value + (r.value or 0)
        o.units = o.units + S.Units(r); o.kills = o.kills + (r.kills or 0)
        out[r.farm] = o
    end
    return out
end

-- ------------------------------------------------------------------ bags
-- Free general-purpose bag slots (profession bags don't take loot). Warns once when it gets low while tracking.
S.BAG_WARN = 2
local bagWarned = false
function S.FreeSlots()
    local free = 0
    local numFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if not numFree then return nil end
    for bag = 0, 4 do
        local n, family = numFree(bag)
        if n and (family or 0) == 0 then free = free + n end
    end
    return free
end
function S.CheckBags()
    local free = S.FreeSlots()
    S.bagsFree = free
    local rec = S.current
    if not free or not rec or rec.paused then return end
    if free <= S.BAG_WARN and not bagWarned then
        bagWarned = true
        local msg = free == 0 and "Bags full - loot is being left on corpses." or ("Bags almost full: " .. free .. " free slot" .. (free == 1 and "" or "s") .. ".")
        ns.Print("|cffff4040" .. msg .. "|r")
        if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage("Shmoney: " .. msg, 1, 0.3, 0.3) end
        if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
    elseif free > S.BAG_WARN + 2 then
        bagWarned = false
    end
end
