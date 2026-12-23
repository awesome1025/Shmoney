-- Shmoney 1.0 acceptance tests: pricing priority, loot/coin parsing, kill counting, gathering,
-- session lifecycle, targeting macro, export codes and farm data integrity.
-- Run: node tests/run.js
local ROOT, TOC = ...
local W = dofile(ROOT .. "/tests/stubs.lua")
local ns = W.LoadAddon(ROOT, TOC, { ["UI.lua"] = true, ["HUD.lua"] = true })
ns.UI = { Refresh = function() end, Toggle = function() end, ShowExport = function() end }
ns.HUD = { Refresh = function() end, Show = function() end }
local check = W.check

-- price stubs: item 1 = trade good, 2 = gear, 3 = soulbound, 4 = no market price
local TSM, AUC, SOLD = {}, {}, {}
local INFO = { [1] = { 50, 7, "" }, [2] = { 300, 4, "INVTYPE_CHEST" }, [3] = { 80, 15, "", 1 }, [4] = { 25, 7, "" } }
ns.Prices.env.tsm = function(source, id) if source == "DBRegionSoldPerDay" then return SOLD[id] end return TSM[id] end
ns.Prices.env.auctionator = function(id) return AUC[id] end
ns.Prices.env.itemInfo = function(id) local i = INFO[id]; if i then return i[1], i[2], i[3], i[4], i[5] end end
local function reprice() ns.Prices.InvalidateCache() end

print("Formatting")
check("FormatMoney", ns.FormatMoney(12345) == "1g 23s 45c", ns.FormatMoney(12345))
check("FormatDuration", ns.FormatDuration(3725) == "1:02:05", ns.FormatDuration(3725))
check("ShortMoney", ns.ShortMoney(123456) == "12g" and ns.ShortMoney(23456) == "2.3g" and ns.ShortMoney(950) == "9s", ns.ShortMoney(123456))

print("Pricing: TSM first, then Auctionator, then vendor")
TSM[1], AUC[1] = 1000, 2000; reprice()
local v, src = ns.Prices.Value(1)
check("auto uses TSM sale price, minus 5% AH cut", v == 950 and src == "TSM", v .. " " .. tostring(src))
TSM[1] = nil; reprice(); v, src = ns.Prices.Value(1)
check("falls back to Auctionator", v == 1900 and src == "Auctionator", v)
AUC[1] = nil; reprice(); v, src = ns.Prices.Value(1)
check("falls back to vendor", v == 50 and src == "vendor", v)
AUC[1] = 40; reprice(); v = ns.Prices.Value(1)
check("never below the vendor price", v == 50, v)
TSM[2] = 99999; reprice(); v = ns.Prices.Value(2)
check("gear valued at vendor by default", v == 300, v)
ns.db.settings.gearAtVendor = false; reprice(); v = ns.Prices.Value(2)
check("gear at market when chosen", v == 94999, v)
ns.db.settings.gearAtVendor = true
print("Pricing: slow sellers")
TSM[4] = 500000; SOLD[4] = 2; reprice(); v, src = ns.Prices.Value(4)
check("sells twice a day: full price", v == 475000 and src == "TSM", v .. " " .. tostring(src))
SOLD[4] = 0.1; reprice(); v, src = ns.Prices.Value(4)
check("one sale every 10 days: about half (normal patience)", math.abs(v - 475000 / (1 + 0.12 * 9)) < 2 and src:find("slow seller ~10d") ~= nil, v .. " " .. tostring(src))
ns.db.settings.sellPatience = "quick"; reprice()
check("quick patience discounts harder", ns.Prices.Value(4) < v, ns.Prices.Value(4))
ns.db.settings.sellPatience = "normal"
SOLD[4] = 0.001; reprice()
check("never below vendor even if it never sells", ns.Prices.Value(4) >= 25, ns.Prices.Value(4))
SOLD[4] = nil; ns.ITEM_SOLD = { [4] = 0.2 }; reprice(); v = ns.Prices.Value(4)
check("without TSM sales data, uses the generated sold/day snapshot", math.abs(v - 475000 / (1 + 0.12 * 4)) < 2, v)
ns.ITEM_SOLD = nil; TSM[4] = nil; reprice()
ns.db.settings.gearAtVendor = true
TSM[3] = 5000; reprice(); v = ns.Prices.Value(3)
check("soulbound items at vendor", v == 80, v)
ns.db.settings.priceSource = "auctionator"; TSM[1], AUC[1] = 1000, 2000; reprice(); v = ns.Prices.Value(1)
check("auctionator mode ignores TSM", v == 1900, v)
ns.db.settings.priceSource = "tsm"; TSM[1] = nil; reprice(); v = ns.Prices.Value(1)
check("tsm mode does not fall back to Auctionator", v == 50, v)
ns.db.settings.priceSource = "vendor"; TSM[1] = 1000; reprice(); v = ns.Prices.Value(1)
check("vendor mode", v == 50, v)
ns.db.settings.priceSource = "auto"; reprice()
TSM[1], AUC[1] = 50000, 2000; reprice(); v, src = ns.Prices.Value(1)
check("auto takes the lower of TSM and Auctionator (inflated TSM average)", v == 1900 and src == "Auctionator", v .. " " .. tostring(src))
INFO[5] = { 1205, 15, "", nil, 0 }; TSM[5] = 463310; reprice(); v, src = ns.Prices.Value(5)
check("grey items at vendor even with a huge TSM price (RMT)", v == 1205 and src == "vendor", v)
ns.FARM_JUNK = ns.FARM_JUNK or {}; ns.FARM_JUNK[6] = true; INFO[6] = { 30, 15, "" }; TSM[6] = 99999; reprice()
check("grey items from the farm list at vendor before the client caches them", ns.Prices.Value(6) == 30, ns.Prices.Value(6))
TSM[1], AUC[1] = 1000, 2000; reprice()
check("values are integers", math.floor(ns.Prices.Value(1)) == ns.Prices.Value(1))

print("Loot and coin parsing")
local link = "|cffffffff|Hitem:7080::::::::60:::::|h[Essence of Water]|h|r"
local id, n = ns.Session.ParseLoot("You receive loot: " .. link .. ".")
check("single loot", id == 7080 and n == 1, tostring(id) .. " " .. tostring(n))
id, n = ns.Session.ParseLoot("You receive loot: " .. link .. "x3.")
check("stacked loot", id == 7080 and n == 3, tostring(id) .. " " .. tostring(n))
check("other players' loot ignored", ns.Session.ParseLoot("Bob receives loot: " .. link .. ".") == nil)
check("pushed items (vendor buys, quest rewards) ignored", ns.Session.ParseLoot("You receive item: " .. link .. ".") == nil)
check("coin", ns.Session.ParseMoney("You loot 1 Gold, 2 Silver, 3 Copper") == 10203)
check("coin share", ns.Session.ParseMoney("Your share of the loot is 5 Silver, 1 Copper.") == 501)
check("pattern escapes magic characters", ns.Session.PatternFromFormat("a.b%s(c)") == "^a%.b(.+)%(c%)$", ns.Session.PatternFromFormat("a.b%s(c)"))

print("Session: kills, loot, time")
local farm = ns.FindFarm(ns.Farms()[1].id)
ns.Session.Start(farm)
local rec = ns.Session.current
check("session starts with spec", rec and rec.class == "MAGE" and rec.spec == "Frost" and rec.points == "11/0/40", rec and rec.points)
local function targetDies(guid, name, extra)
    W.target = { guid = guid, name = name, dead = false }
    for k, v in pairs(extra or {}) do W.target[k] = v end
    ns.Session.CheckTarget() -- alive: nothing
    W.target.dead = true
    ns.Session.CheckTarget(); ns.Session.CheckTarget()
end
targetDies("Creature-0-1-1-1-7086-01", "Toxic Horror")
check("your dead target is a kill", rec.kills == 1 and rec.mobs["Toxic Horror"] == 1, rec.kills)
ns.Session.CheckTarget()
check("same mob not counted twice", rec.kills == 1, rec.kills)
targetDies("Creature-0-1-1-1-7086-04", "Toxic Horror", { tapDenied = true })
check("other players' kills not counted", rec.kills == 1, rec.kills)
targetDies("Player-1-0009", "SomeGnome", { player = true })
check("dead players not counted", rec.kills == 1, rec.kills)
W.target = nil
W.lootSources = { "Creature-0-1-1-1-7086-01", "Creature-0-1-1-1-7086-02", "Creature-0-1-1-1-7086-02" }
W.Fire("LOOT_OPENED")
check("looting an AoE pile counts each new corpse once", rec.kills == 2, rec.kills)
W.lootSources = nil
check("kills recorded per subzone", rec.zones["Irontree Woods"] == 2)
check("clock waits for the first kill", rec.waiting == false and rec.active == 0)
W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
W.Fire("CHAT_MSG_MONEY", "You loot 3 Silver")
check("loot and coin added", rec.items[7080] == 2 and rec.coin == 300, tostring(rec.items[7080]) .. " " .. rec.coin)
W.Tick(30)
check("active time counts", rec.active == 30, rec.active)
ns.Session.TogglePause(); W.Tick(10)
W.Fire("CHAT_MSG_MONEY", "You loot 3 Silver")
check("paused: no time, no loot", rec.active == 30 and rec.coin == 300, rec.active .. " " .. rec.coin)
ns.Session.TogglePause(); rec.lastEarn = rec.active; W.afk = true; W.Tick(10); W.afk = false
check("AFK time excluded", rec.active == 30, rec.active)
check("manual pause is separate from AFK", not rec.paused)
W.Tick(3570)
check("per-hour math", math.abs(ns.Session.PerHour(rec.kills, rec) - 2) < 1e-9, ns.Session.PerHour(rec.kills, rec))
TSM[7080] = 50000; INFO[7080] = { 400, 7, "" }; reprice()
check("live value = coin + items at your prices", ns.Session.Value(rec) == 300 + 2 * 47500, ns.Session.Value(rec))
ns.Session.Stop()
local saved = ns.db.sessions[#ns.db.sessions]
check("stop saves the session with a frozen value and code", saved and saved.value == 95300 and saved.code and saved.code:sub(1, 5) == "SHM1:", saved and saved.value)
check("no running session after stop", ns.Session.current == nil and ns.charDB.active == nil)
ns.Session.Start(farm); W.Tick(20); ns.Session.Stop()
check("sessions under a minute are not saved", #ns.db.sessions == 1, #ns.db.sessions)

print("Gathering, fishing, dungeon runs")
local herb = nil
for _, f in ipairs(ns.Farms()) do if f.type == "herb" then herb = f; break end end
ns.Session.Start(herb); rec = ns.Session.current
ns.Session.OnSpellSucceeded("Herb Gathering")
W.Fire("LOOT_OPENED")
W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:13463::::|h[Dreamfoil]|h|rx3.")
check("herb node counted and loot tagged as herb", rec.gathers.herb == 1 and rec.itemsBy.herb[13463] == 3 and ns.Session.Units(rec) == 1)
W.gametime = W.gametime + 30
W.Fire("LOOT_OPENED")
W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r.")
check("later corpse loot tagged as mob", rec.itemsBy.mob[2589] == 1)
W.Fire("LOOT_CLOSED"); ns.Session.OnSpellSucceeded("Fishing"); W.Fire("LOOT_OPENED")
check("a fishing catch is counted when the loot window opens", rec.gathers.fish == 1)
ns.Session.Stop(true)
check("discard saves nothing", #ns.db.sessions == 1)
local dg; for _, f in ipairs(ns.Farms()) do if f.type == "dungeon" then dg = f; break end end
W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")
ns.Session.Start(dg); rec = ns.Session.current
W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
W.inInstance = false; W.Fire("PLAYER_ENTERING_WORLD")
W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
check("dungeon runs counted on each entry", rec.runs == 2, rec.runs)
-- /reload inside the dungeon: the addon's memory is wiped (wasInInstance starts false), the saved session isn't
ns.Session.current = nil; W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA"); W.inInstance = true
ns.Session.Restore()
W.Fire("PLAYER_ENTERING_WORLD")
check("a /reload inside a dungeon is not a new run", ns.Session.current == rec and rec.runs == 2, rec.runs)
ns.Session.Stop(true)
W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")

print("Waiting state and reset")
ns.Session.Start(farm); rec = ns.Session.current
W.Tick(15)
check("no time before the first kill or loot", rec.waiting and rec.active == 0, rec.active)
W.Fire("CHAT_MSG_MONEY", "You loot 1 Silver"); W.Tick(15)
check("time starts with the first coin", not rec.waiting and rec.active == 15, rec.active)
ns.Session.Reset()
check("reset starts the same farm over, waiting", ns.Session.current ~= rec and ns.Session.current.farm == farm.id and ns.Session.current.waiting and ns.Session.current.coin == 0)
ns.Session.Stop(true)
ns.Session.Start(nil)
check("quick start with no farm", ns.Session.current.farm == "custom" and ns.Session.current.waiting)
ns.Session.Stop(true)

print("Price breakdown")
local bd = ns.Prices.Breakdown({ [1] = 2, [4] = 3 })
check("breakdown splits AH and vendor values, vendor floor", bd.ah == 1900 and bd.vendor == 75 and bd.floor == 175 and bd.items == 5,
    bd.ah .. " " .. bd.vendor .. " " .. bd.floor .. " " .. bd.items)

print("Instance sessions (new raids, 5-man trash)")
do
    if ns.Session.current then ns.Session.Stop(true) end
    local realSessions, wasIn = ns.db.sessions, W.inInstance
    ns.db.sessions, W.inInstance = {}, false
    local before = 0
    local realIn = IsInInstance
    IsInInstance = function() if W.inInstance then return true, W.instKind or "raid" end return false, "none" end
    GetInstanceInfo = function() return "Molten Depths", "raid", 9, "40 Player", 40, 0, false, 9999 end
    W.group = 25; GetNumGroupMembers = function() return W.group end
    -- an open-world session is running, then you zone into the raid
    ns.Session.OnSpellSucceeded("Fishing"); W.lootSources = { "GameObject-0-1-1-1-35591-00009" }; W.Fire("LOOT_OPENED"); W.Fire("LOOT_CLOSED"); W.lootSources = nil
    W.Tick(120)
    W.inInstance = true; W.Fire("ZONE_CHANGED_NEW_AREA")
    check("zoning into a raid ends the open-world auto session", ns.Session.current == nil and #ns.db.sessions == before + 1, #ns.db.sessions)
    targetDies("Creature-0-1-1-1-99001-0000AA01", "Molten Hound")
    local r = ns.Session.current
    check("first kill in the raid starts that raid's session", r and r.farm == "instance:9999" and r.farmName == "Molten Depths (raid)" and r.instance.kind == "raid", r and r.farm)
    W.group = 32; W.Tick(90)
    check("...it keeps the biggest group size", r.group == 32, r.group)
    W.Fire("ZONE_CHANGED_NEW_AREA") -- a new area inside the same raid
    check("moving around inside the raid keeps the session", ns.Session.current == r)
    local p = ns.Export.Payload(r)
    check("its code says which instance and group size", p.farm == "instance:9999" and p.instance.name == "Molten Depths" and p.group == 32)
    W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")
    check("leaving the raid ends and saves it", ns.Session.current == nil and ns.db.sessions[#ns.db.sessions].farm == "instance:9999")
    IsInInstance, GetInstanceInfo, GetNumGroupMembers, W.group, W.target = realIn, nil, nil, nil, nil
    ns.db.sessions, W.inInstance = realSessions, wasIn
end

print("Instance clock, split instances, new items")
do
    if ns.Session.current then ns.Session.Stop(true) end
    local realSessions, wasIn, realIn, realItem = ns.db.sessions, W.inInstance, IsInInstance, GetItemInfo
    ns.db.sessions, W.inInstance = {}, true
    IsInInstance = function() if W.inInstance then return true, "party" end return false, "none" end
    W.instID, W.instName = 230, "Blackrock Depths"
    GetInstanceInfo = function() return W.instName, "party", 1, "Normal", W.instMax or 5, 0, false, W.instID end
    W.Fire("ZONE_CHANGED_NEW_AREA"); W.Tick(60) -- walking in, buffing
    check("in a dungeon nothing runs before the first fight", ns.Session.current == nil)
    W.Fire("PLAYER_REGEN_DISABLED"); W.Tick(25); W.Fire("PLAYER_REGEN_ENABLED")
    local r = ns.Session.current
    check("a fight you come out of alive starts the dungeon's session (hidden mobs or not)", r and r.farm == "instance:230" and not r.waiting)
    check("...its clock counts that fight, not the walk in", r and r.active == 25, r and r.active)
    W.Tick(10)
    check("...and runs on from there", r and r.active == 35, r and r.active)
    -- a wipe: release, ghost out, run back in. Same session, same clock, the corpse run counts
    r = ns.Session.current
    local ghost = false
    UnitIsDeadOrGhost = function(u) return u == "player" and ghost end
    W.Fire("PLAYER_REGEN_DISABLED"); ghost = true; W.Fire("PLAYER_REGEN_ENABLED")
    W.inInstance = false; W.Fire("PLAYER_ENTERING_WORLD"); W.Tick(40)
    check("released after a wipe: the dungeon session carries on outside", ns.Session.current == r and r.active == 75, r.active)
    W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD"); ghost = false; W.Tick(5)
    check("...and back inside it's the same session, clock still running", ns.Session.current == r and r.active == 80 and #ns.db.sessions == 0, r.active)
    -- wipe again, resurrect at the spirit healer and don't go back in
    ghost = true; W.inInstance = false; W.Fire("PLAYER_ENTERING_WORLD"); ghost = false
    W.Tick(ns.Session.GHOST_GRACE)
    check("alive outside for 10 minutes after a wipe: the run is over and saved, minus that wait",
        ns.Session.current == nil and #ns.db.sessions == 1 and ns.db.sessions[1].active == 80, ns.db.sessions[1] and ns.db.sessions[1].active)
    W.inInstance = true; ns.db.sessions = {}; W.Fire("PLAYER_ENTERING_WORLD")
    UnitIsDeadOrGhost = nil
    -- a wipe isn't a kill
    UnitIsDeadOrGhost = function(u) return u == "player" end
    W.Fire("PLAYER_REGEN_DISABLED"); W.Tick(5); W.Fire("PLAYER_REGEN_ENABLED")
    check("a fight you died in starts nothing", ns.Session.current == nil)
    UnitIsDeadOrGhost = nil
    -- open world: fights alone don't start anything
    W.inInstance = false
    W.Fire("PLAYER_REGEN_DISABLED"); W.Tick(5); W.Fire("PLAYER_REGEN_ENABLED")
    check("outside instances a fight alone starts nothing", ns.Session.current == nil)
    -- Blackrock Spire: one instance, two runs
    W.inInstance, W.instID, W.instName, W.instMax = true, 229, "Blackrock Spire", 10
    W.Fire("PLAYER_REGEN_DISABLED")
    targetDies("Creature-0-1-1-1-9816-0000BB01", "Pyroguard Emberseer")
    r = ns.Session.current
    check("Emberseer says Upper Blackrock Spire", r and r.farm == "instance:229:ubrs" and r.farmName == "Upper Blackrock Spire (10-man)", r and r.farmName)
    check("...and the code says so", ns.Export.Payload(r).instance.name == "Upper Blackrock Spire")
    ns.Session.Stop(true)
    for i = 1, 2 do targetDies("Creature-0-1-1-1-9583-0000CC0" .. i, "Spirestone Warlord") end
    r = ns.Session.current
    check("two Spirestone ogres aren't enough to tell", r and r.farm == "instance:229", r and r.farm)
    targetDies("Creature-0-1-1-1-9583-0000CC03", "Spirestone Warlord")
    check("three are: Lower Blackrock Spire (5-man)", r.farm == "instance:229:lbrs" and r.farmName == "Lower Blackrock Spire (5-man)", r.farmName)
    -- new items: what the game says about them goes into the code
    W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffa335ee|Hitem:99901::::|h[Shard of the Deep]|h|r.")
    W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r.")
    GetItemInfo = function(id) if id == 99901 then return "Shard of the Deep", nil, 4, 66, 60, "Trade Goods", "", 20, "", 1, 1234, 7, 0, 0 end end
    W.Tick(60); ns.Session.Stop()
    local saved = ns.db.sessions[#ns.db.sessions]
    local p = saved and ns.Export.Payload(saved)
    check("new loot is described in the code (name, quality, vendor price)", p and p.seen and p.seen[99901] and p.seen[99901].n == "Shard of the Deep"
        and p.seen[99901].q == 4 and p.seen[99901].s == 1234, p and p.seen and "seen" or "none")
    check("...items Shmoney already knows aren't", p and p.seen and p.seen[2589] == nil)
    -- a dungeon farm started inside waits for the first kill too
    local dg; for _, f in ipairs(ns.Farms()) do if f.type == "dungeon" then dg = f; break end end
    W.target = nil; W.Fire("PLAYER_REGEN_ENABLED")
    ns.Session.Start(dg); r = ns.Session.current
    W.Tick(30)
    check("a dungeon farm started inside waits for the first kill", r.waiting and r.active == 0 and r.runs == 1, r.active)
    targetDies("Creature-0-1-1-1-1111-0000DD01", "Scholomance Student")
    UnitIsDeadOrGhost = function(u) return u == "player" end
    W.inInstance = false; W.Fire("PLAYER_ENTERING_WORLD"); W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
    UnitIsDeadOrGhost = nil
    check("a corpse run back in isn't a new dungeon run", r.runs == 1, r.runs)
    W.inInstance = false; W.Fire("PLAYER_ENTERING_WORLD"); W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
    check("...going back in alive (a reset) is", r.runs == 2, r.runs)
    ns.Session.Stop(true)
    GetItemInfo, IsInInstance, GetInstanceInfo, W.instID, W.instName, W.instMax = realItem, realIn, nil, nil, nil, nil
    ns.db.sessions, W.inInstance, W.target = realSessions, wasIn, nil
end

print("Loot feed names the mob")
do
    if ns.Session.current then ns.Session.Stop(true) end
    W.target = nil
    -- a nameplate showed this mob earlier; you loot it without targeting it
    local savedG, savedN = UnitGUID, UnitName
    UnitGUID = function(u) if u == "nameplate1" then return "Creature-0-1-1-1-10317-0000EE01" end return savedG(u) end
    UnitName = function(u) if u == "nameplate1" then return "Blackhand Elite" end return savedN(u) end
    ns.Safe("plate", ns.Mobs.UpdatePlate, "nameplate1")
    UnitGUID, UnitName = savedG, savedN
    W.lootSources = { "Creature-0-1-1-1-10317-0000EE01" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_MONEY", "You loot 63 Copper"); W.Fire("LOOT_CLOSED")
    local rec = ns.Session.current
    check("a corpse you didn't target is named from what the nameplate showed", rec and ns.Session.Feed(rec, 1)[1].src == "Blackhand Elite",
        rec and ns.Session.Feed(rec, 1)[1].src)
    W.gametime = W.gametime + 5
    W.lootSources = { "Creature-0-1-1-1-10317-0000EE02", "Creature-0-1-1-1-10317-0000EE03" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_MONEY", "You loot 2 Silver"); W.Fire("LOOT_CLOSED")
    check("two of the same mob: 'Blackhand Elite x2'", ns.Session.Feed(rec, 1)[1].src == "Blackhand Elite x2", ns.Session.Feed(rec, 1)[1].src)
    -- the sources come through only on the second announcement (LOOT_OPENED after LOOT_READY)
    W.gametime = W.gametime + 5
    W.lootSources = { "x" }
    local realSrc = GetLootSourceInfo
    GetLootSourceInfo = function() return nil end
    W.Fire("LOOT_READY")
    GetLootSourceInfo = realSrc
    W.lootSources = { "Creature-0-1-1-1-10317-0000EE04" }
    W.Fire("LOOT_OPENED"); W.Fire("CHAT_MSG_MONEY", "You loot 1 Silver"); W.Fire("LOOT_CLOSED")
    check("sources read again when the first look found none", ns.Session.Feed(rec, 1)[1].src == "Blackhand Elite" and rec.kills == 4,
        ns.Session.Feed(rec, 1)[1].src .. " " .. rec.kills)
    W.lootSources = nil
    ns.Session.Stop(true)
end

print("Quest rewards and caches aren't farm income")
do
    if ns.Session.current then ns.Session.Stop(true) end
    W.target = nil
    W.lootSources = { "Creature-0-1-1-1-7086-0000FF01" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:2589::::|h[Linen Cloth]|h|r."); W.Fire("LOOT_CLOSED")
    local rec = ns.Session.current
    local realCItem = C_Item
    C_Item = { GetItemIDByGUID = function(g) return tonumber(g:match("^Item%-%d+%-%d+%-(%d+)")) end }
    -- the weekly's cache: opened, never looted here
    W.gametime = W.gametime + 5
    W.lootSources = { "Item-1-0-77001" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:7910::::|h[Star Ruby]|h|r.")
    W.Fire("CHAT_MSG_MONEY", "You loot 20 Gold"); W.Fire("LOOT_CLOSED")
    W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:7910::::|h[Star Ruby]|h|r.") -- a late message
    check("a cache you didn't loot on this farm doesn't count (items or coin)", rec.items[7910] == nil and rec.coin == 0, tostring(rec.items[7910]) .. " " .. rec.coin)
    -- a junkbox you looted here does
    W.gametime = W.gametime + 5
    W.lootSources = { "Creature-0-1-1-1-7086-0000FF02" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:16885::::|h[Heavy Junkbox]|h|r."); W.Fire("LOOT_CLOSED")
    W.gametime = W.gametime + 5
    W.lootSources = { "Item-1-0-16885" }
    W.Fire("LOOT_READY"); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:4338::::|h[Mageweave Cloth]|h|r."); W.Fire("LOOT_CLOSED")
    check("a junkbox looted on this farm still counts", rec.items[4338] == 1)
    -- handing in a quest
    W.gametime = W.gametime + 5
    W.Fire("QUEST_COMPLETE"); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:7910::::|h[Star Ruby]|h|r.")
    W.Fire("CHAT_MSG_MONEY", "You loot 20 Gold"); W.Fire("QUEST_FINISHED")
    W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:7910::::|h[Star Ruby]|h|r.")
    check("quest rewards don't count", rec.items[7910] == nil and rec.coin == 0)
    W.gametime = W.gametime + 5
    W.Fire("CHAT_MSG_MONEY", "You loot 3 Silver")
    check("...loot a few seconds later does", rec.coin == 300, rec.coin)
    SlashCmdList.SHMONEY("remove |cffffffff|Hitem:4338::::|h[Mageweave Cloth]|h|r")
    check("/shmoney remove takes an item out of the session", rec.items[4338] == nil and rec.itemsBy.mob[4338] == nil)
    C_Item, W.lootSources = realCItem, nil
    ns.Session.Stop(true)
end

print("What's inside a box")
do
    local b = ns.BoxContents(21228)
    check("a Mithril Bound Trunk lists its expected contents and coin", b and #b.items > 3 and b.coin > 0 and b.total > b.coin)
    local sum = b.coin; for _, x in ipairs(b.items) do sum = sum + x[3] end
    check("...and its value is what's inside, at your prices", math.abs(sum - b.total) < 1 and ns.PredictValue(21228) >= math.floor(b.total))
end

print("Secret values (dungeons and raids)")
do
    -- a stand-in for the client's secret values: any use beyond passing it around is an error
    local SECRET = setmetatable({}, { __index = function() error("attempt to index a secret value") end,
        __eq = function() error("compare secret") end, __concat = function() error("concat secret") end })
    issecretvalue = function(v) return rawequal(v, SECRET) end
    local saved = { UnitGUID, UnitName, UnitIsTapDenied, UnitCanAttack, UnitIsDead, GetLootSourceInfo, C_NamePlate }
    if ns.Session.current then ns.Session.Stop(true) end
    ns.db.errors = nil
    UnitGUID = function() return SECRET end
    UnitName = function(u) if u == "player" then return "Tester" end return SECRET end
    UnitIsTapDenied = function() return SECRET end
    UnitCanAttack = function() return SECRET end
    GetLootSourceInfo = function() return SECRET, 1 end
    W.target = { guid = "x", name = "x", dead = true }
    ns.Session.CheckTarget()
    W.lootSources = { "x" }; W.Fire("LOOT_READY"); W.Fire("LOOT_OPENED"); W.Fire("LOOT_CLOSED")
    W.Fire("CHAT_MSG_LOOT", SECRET); W.Fire("CHAT_MSG_MONEY", SECRET)
    local plate = { CreateTexture = function() error("no icon for a hidden mob") end }
    C_NamePlate = { GetNamePlateForUnit = function() return plate end, GetNamePlates = function() return { plate } end }
    ns.Safe("plate", ns.Mobs.UpdatePlate, "nameplate1")
    check("hidden unit details: no errors anywhere", ns.db.errors == nil, ns.db.errors and ns.db.errors[1].msg)
    check("...and nothing is counted from them", ns.Session.current == nil or ns.Session.current.kills == 0)
    check("UnitQ: a secret argument is never passed on", ns.UnitQ(function() error("called") end, SECRET) == nil)
    UnitGUID, UnitName, UnitIsTapDenied, UnitCanAttack, UnitIsDead, GetLootSourceInfo, C_NamePlate = (table.unpack or unpack)(saved, 1, 7)
    issecretvalue, W.target, W.lootSources = nil, nil, nil
    if ns.Session.current then ns.Session.Stop(true) end
end

print("Fits me: gathering skills")
local wreck = ns.FindFarm("fish:floating-wreckage:feralas")
local herbF; for _, f in ipairs(ns.Farms()) do if f.type == "herb" and (f.skillReq or 0) > 100 then herbF = f; break end end
check("no skill readable: fishing and herb farms still show", ns.FitsPlayer(wreck) and ns.FitsPlayer(herbF))
-- the skill tab with Secondary Skills folded away: Fishing 300 sits under the collapsed header
local lines = { { "Professions", true, true }, { "Leatherworking", false, false, 250, 0, 0 },
    { "Secondary Skills", true, false }, { "Fishing", false, false, 300, 0, 25 } }
local function visible() local v = {}; local hide = false
    for _, l in ipairs(lines) do if l[2] then v[#v + 1] = l; hide = not l[3] elseif not hide then v[#v + 1] = l end end return v end
GetNumSkillLines = function() return #visible() end
GetSkillLineInfo = function(i) local l = visible()[i]; if l then return l[1], l[2], l[3], l[4], nil, l[6] end end
ExpandSkillHeader = function(i) visible()[i][3] = true end
CollapseSkillHeader = function(i) visible()[i][3] = false end
ns.SkillLinesReset()
check("fishing read through a collapsed header (300 + 25 lure)", ns.Legacy.FishingSkill() == 325, ns.Legacy.FishingSkill())
check("...and the header is folded back the way it was", lines[3][3] == false)
check("fishing 300 fits the trunk wreckage", ns.FitsPlayer(wreck))
lines[4][4], lines[4][6] = 150, 0; ns.SkillLinesReset()
check("fishing 150 doesn't (the zone needs 205)", not ns.FitsPlayer(wreck))
check("skills readable and no Herbalism: herb farms hidden", not ns.FitsPlayer(herbF))
local expands = 0; local realExpand = ExpandSkillHeader
ExpandSkillHeader = function(i) expands = expands + 1; realExpand(i) end
ns.SkillLinesReset(); lines[3][3] = false
for _, f in ipairs(ns.Farms()) do ns.FitsPlayer(f) end
check("the farm list reads your skills once, not once per farm", expands == 1, expands)
GetNumSkillLines, GetSkillLineInfo, ExpandSkillHeader, CollapseSkillHeader = nil, nil, nil, nil
ns.SkillLinesReset()

print("Expected g/h range")
local lo, hi = ns.FarmRange(wreck)
local pred, rare = ns.FarmPrediction(wreck)
check("range: low under the model, high includes rare drops", lo and lo <= pred * ns.RANGE_LOW + 1 and hi >= pred, tostring(lo) .. " " .. tostring(hi) .. " " .. pred)
check("range text from 10g: whole gold, one icon", ns.RangeText(180000, 310000) == "18-31" .. ns.GOLD_ICON, ns.RangeText(180000, 310000))
local rep; for _, f in ipairs(ns.Farms()) do if f.reportedGPH then rep = f; break end end
if rep then local a, b = ns.FarmRange(rep); check("reported ranges are used as they are", a == rep.reportedGPH[1] * 10000 and b == rep.reportedGPH[2] * 10000) end

print("Solo dungeon routes")
local rogue, mara
for _, f in ipairs(ns.Farms()) do
    if f.id == "dungeon:brd-pickpocket" then rogue = f elseif f.id == "dungeon:maraudon-princess" then mara = f end
end
check("routes have steps and classes", rogue and #rogue.steps >= 3 and rogue.classes[1] == "ROGUE" and mara and #mara.steps >= 3)
check("rogue-only route hidden for a mage", not ns.FitsPlayer(rogue))
check("Maraudon route fits a level 60 mage", ns.FitsPlayer(mara))
check("routes are priced per hour, max 5 runs", (mara.perHour or 9) <= 5 and ns.FarmPrediction(mara) > 0)
check("full clears only for low-level dungeons, done at 60", (function() for _, f in ipairs(ns.Farms()) do if f.lowLevel then
    local hi = tonumber((f.requires[1] or ""):match("mobs %d+%-(%d+)")); if f.lvlMin ~= 60 or not hi or hi > 50 then return false end end end return true end)())
check("reported range is the headline for researched routes", rogue.reportedGPH and ns.FarmPrediction(rogue) == 500000 and ns.FarmPrediction(rogue, "model") > 0,
    tostring(ns.FarmPrediction(rogue)))
local wreck; for _, f in ipairs(ns.Farms()) do if f.pool == "floating-wreckage" then wreck = f; break end end
check("Floating Wreckage pools valued by trunk contents", wreck and ns.FarmPrediction(wreck) > 50000, wreck and ns.FarmPrediction(wreck))
check("contents value used for boxes in predictions", ns.PredictValue(21228) > 1000, ns.PredictValue(21228))
local pool; for _, f in ipairs(ns.Farms()) do if f.id:find("elemental%-water") then pool = f end end
check("Azshara Elemental Water pools listed with spots (two spawns 12 yards apart are one spot)", pool and pool.spots and #pool.spots == 6, pool and #pool.spots)
check("Elemental Water warns its spots are unconfirmed", pool and pool.warning and pool.warning:find("Unconfirmed") ~= nil)
local wz = {}
for _, f in ipairs(ns.Farms()) do if f.pool == "floating-wreckage" then wz[f.zone] = f end end
check("Floating Wreckage is a farm per zone", wz.Feralas and wz.Tanaris and wz.Azshara and wz["Stranglethorn Vale"] and true)
check("old wreckage ids still resolve (Feralas, Azshara)", ns.FindFarm("fish:floating-wreckage:feralas") == wz.Feralas and ns.FindFarm("fish:floating-wreckage:azshara") == wz.Azshara)
check("Azshara wreckage ranks below Feralas (fewer live pools)", ns.FarmPrediction(wz.Azshara) < ns.FarmPrediction(wz.Feralas))

print("Legacy perks, layers, requirements")
local LG = ns.Legacy
check("no perks by default", LG.Rank("luremaster") == 0 and LG.Layers() == 1)
local base = ns.FarmPrediction(pool)
SlashCmdList.SHMONEY("legacy luremaster 2")
check("/shmoney legacy sets a rank", LG.Rank("luremaster") == 2)
local withLure = ns.FarmPrediction(pool)
check("Luremaster 2 = +50% catches on fishing farms", math.abs(withLure / base - 1.5) < 0.01, withLure / base)
SlashCmdList.SHMONEY("legacy luremaster 9")
check("ranks capped at the perk max", LG.Rank("luremaster") == 2)
SlashCmdList.SHMONEY("legacy luremaster 0")
ns.db.settings.layers = 3
check("layer hopping is not counted in predictions", ns.FarmPrediction(pool) == base, ns.FarmPrediction(pool))
check("spawn-limited farms are tagged, no layer math", pool.layers ~= nil and not (ns.Legacy.ModifierNote(pool) or ""):find("layer"))
ns.db.settings.layers = 1
local herbF, scarceID
for _, f in ipairs(ns.Farms()) do
    if f.type == "ore" and not herbF then
        for _, it in ipairs(f.items) do if ns.FARM_SCARCE[it[1]] and it[3] ~= 1 then herbF, scarceID = f, it end end
    end
end
check("an ore route carries a scarce material (gems)", herbF ~= nil)
if herbF then
    local before = ns.FarmPrediction(herbF)
    LG.SetRank("bountifulHarvest", 5)
    local gain = ns.FarmPrediction(herbF) - before
    local expect = math.floor(ns.Prices.Value(scarceID[1]) * scarceID[2] * 1.0)
    check("Bountiful Harvest 5 doubles scarce materials", gain >= expect - 2, gain .. " vs at least " .. expect)
    LG.SetRank("bountifulHarvest", 0)
end
check("catch chance: below zone skill = 0", LG.CatchChance(pool, 200) == 0)
check("catch chance: 255 in a 205 zone = 55%", math.abs(LG.CatchChance(pool, 255) - 0.55) < 0.001)
check("catch chance: 300 in a 205 zone = 100%", LG.CatchChance(pool, 300) == 1)
local req = table.concat(LG.RequirementLines(pool), " | ")
check("pool requirements name the fishing skill", req:find("Fishing 205") ~= nil and req:find("300") ~= nil, req)
check("route requirements listed", table.concat(LG.RequirementLines(mara), " "):find("Scepter of Celebras") ~= nil)
check("sessions record legacy ranks", (function() ns.Session.Start(farm); local r = ns.Session.current; ns.Session.Stop(true); return r.legacy ~= nil end)())

print("Crafting")
local crafts = ns.Crafts.List()
check("recipes loaded", #crafts > 1000, #crafts)
local vialID = 3371 -- Crystal Vial, vendor-sold
check("vendor reagent cost", ns.Crafts.MatCost(vialID) == ns.CRAFT_VENDOR[vialID])
ns.Legacy.SetRank("bartering", 2)
check("Bartering 2 = -10% on vendor reagents", ns.Crafts.MatCost(vialID) == math.floor(ns.CRAFT_VENDOR[vialID] * 0.9 + 0.5), ns.Crafts.MatCost(vialID))
ns.Legacy.SetRank("bartering", 0)
TSM[2447] = 100; TSM[2449] = 200; TSM[3382] = 5000; INFO[3382] = { 20, 0, "" }; reprice()
local c1; for _, c in ipairs(crafts) do if c.i == 3382 then c1 = c end end
local e = ns.Crafts.Evaluate(c1)
check("craft cost = reagents (AH or vendor)", e.cost == 100 + 2 * 200 + 4, e.cost)
check("craft profit uses AH after cut", e.ah == 4750 and e.profit == 4750 - e.cost, tostring(e.ah) .. " " .. tostring(e.profit))
TSM[3382] = nil; reprice(); e = ns.Crafts.Evaluate(c1)
check("vendor flip math", e.vendor == 20 and e.vendorProfit == 20 - e.cost)
TSM[2447], TSM[2449] = nil, nil; reprice()

print("Blocked-action reporting")
ns.Breadcrumb("clicked Target macro")
W.Fire("ADDON_ACTION_FORBIDDEN", "Shmoney", "PickupMacro()")
check("blocked call names what you did just before", W.printed[#W.printed]:find("Target macro") ~= nil and ns.db.blocked[1].after == "clicked Target macro")
SlashCmdList.SHMONEY("debug")
check("/shmoney debug lists it", (function() for _, l in ipairs(W.printed) do if l:find("1%).*PickupMacro") then return true end end end)())

print("Restore after reload")
ns.Session.Start(farm); W.Tick(5)
local active = ns.charDB.active
ns.Session.current = nil
ns.Session.Restore()
check("unfinished session restored, waiting for the next kill or loot", ns.Session.current == active and not active.paused and active.waiting == true)
ns.Session.Stop(true)

print("Long break ends the session")
ns.Session.Start(farm)
ns.Session.Begin(ns.Session.current); W.Tick(120)
local stale = ns.charDB.active
local nSaved = #ns.db.sessions
ns.Session.current = nil
W.now = W.now + 600 -- 10 minutes away: still the same session
ns.Session.Restore()
check("short break resumes the session", ns.Session.current == stale)
ns.Session.current = nil
W.now = W.now + 3 * 86400 -- logged off for a few days
ns.Session.Restore()
check("long break saves the old session and starts nothing", ns.Session.current == nil and ns.charDB.active == nil
    and #ns.db.sessions == nSaved + 1 and ns.db.sessions[#ns.db.sessions].active >= 120)
stale.seenAt = nil; stale.stop = nil
ns.charDB.active, nSaved = stale, #ns.db.sessions
ns.Session.Restore()
check("old session without seenAt is closed too", ns.Session.current == nil and #ns.db.sessions == nSaved + 1)
for _ = 1, 2 do table.remove(ns.db.sessions) end -- later tests count the saved sessions

print("Dungeon run guide (Zul'Farrak)")
do
    local G = ns.Guide
    local realIn = IsInInstance
    IsInInstance = function() if W.inInstance then return true, "party" end return false, "none" end
    GetInstanceInfo = function() return "Zul'Farrak", "party", 1, "Normal", 5, 0, false, 209 end
    W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")
    ns.charDB.entries, ns.charDB.lastInst, ns.charDB.guide, ns.charDB.guideRuns = nil, nil, nil, nil
    local classes = {}
    for _, f in ipairs(ns.Farms()) do
        if f.guide and f.guide.instance == 209 then for _, c in ipairs(f.classes or {}) do classes[c] = f end end
    end
    local n = 0; for _ in pairs(classes) do n = n + 1 end
    check("ZF guides for 9 classes", n == 9, n)
    local mage = classes.MAGE
    check("guide has the Tanaris entrance and boss steps", mage.guide.entrance.map and mage.guide.entrance.x and mage.guide.steps[3].boss == "Antu'sul")
    local palSteps = {}; for _, st in ipairs(classes.PALADIN.guide.steps) do palSteps[#palSteps + 1] = st.boss or "" end
    check("the paladin route skips Antu'sul", not table.concat(palSteps, ","):find("Antu"))
    check("your class's guide comes first", G.ForInstance(209)[1] == mage)

    G.Start(mage, true)
    check("outside: starts at the ride in", ns.charDB.guide.step == 1 and mage.guide.steps[1].out)
    W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
    check("going in starts the run at the first inside step and counts an entry", ns.charDB.guide.step == 2 and ns.charDB.guide.inside and G.EntriesThisHour() == 1)
    W.Fire("ENCOUNTER_END", 594, "Antu'sul", 1, 5, 1)
    check("a boss kill moves the card on", mage.guide.steps[ns.charDB.guide.step].boss == "Theka")
    W.Fire("ENCOUNTER_END", 595, "Theka the Martyr", 1, 5, 0)
    check("a wipe doesn't", mage.guide.steps[ns.charDB.guide.step].boss == "Theka")
    W.Fire("ENCOUNTER_END", 596, "Witch Doctor Zum'rah", 1, 5, 1)
    check("killing a later boss jumps past it", mage.guide.steps[ns.charDB.guide.step - 1].boss == "Zum'rah")
    G.Restore(); W.Fire("PLAYER_ENTERING_WORLD")
    check("a /reload inside isn't an entry", G.EntriesThisHour() == 1 and ns.charDB.guide.inside)
    W.Tick(300)
    W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")
    local st = mage.guide.steps[ns.charDB.guide.step]
    check("walking out goes to the reset step and saves the run time", st.out and st.t:find("Reset") and ns.charDB.guideRuns[mage.id].best >= 300)
    for _ = 1, 4 do W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD"); W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA") end
    check("5 entries an hour: the card says when the next one is free", G.EntriesThisHour() == 5 and G.NextEntryIn() > 3000)
    W.now = W.now + 3601
    check("an hour later you can go in again", G.NextEntryIn() == 0)
    G.Next(); G.Go(#mage.guide.steps + 1)
    check("past the last step the guide starts over", ns.charDB.guide.step == 1)

    G.Stop()
    W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
    check("entering ZF opens the guide for your class", G.Farm() == mage)
    ns.Session.current = nil; ns.charDB.active = nil
    local rec = ns.Session.AutoStart("mob")
    check("the auto session inside is the guide's route", rec and rec.farm == mage.id and rec.instance and rec.instance.id == 209)
    ns.Session.Stop(true)
    G.Slash("off")
    check("/shmoney guide off closes it", G.Farm() == nil)
    W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA"); W.inInstance = true; W.Fire("PLAYER_ENTERING_WORLD")
    check("after you close it, it doesn't open by itself there again", G.Farm() == nil)
    G.Start(mage)
    check("starting one yourself brings it back", G.Farm() == mage and not ns.charDB.guideOff[209])
    G.Stop()
    W.inInstance = false; W.Fire("ZONE_CHANGED_NEW_AREA")
    IsInInstance, GetInstanceInfo = realIn, nil
    ns.charDB.entries, ns.charDB.lastInst, ns.charDB.guideRuns, ns.charDB.guideOff = nil, nil, nil, nil
end

print("Targeting macro")
local body, count = ns.Macros.Body({ "Black Slayer", "Scorpok Stinger" })
check("macro text", body == "/cleartarget [dead][help]\n/targetexact [noexists] Black Slayer\n/targetexact [noexists] Scorpok Stinger" and count == 2, body)
local many = {}; for i = 1, 30 do many[i] = "Very Long Mob Name Number " .. i end
body, count = ns.Macros.Body(many)
check("macro stays within 255 characters", #body <= 255 and count > 3, #body)
local mobFarm; for _, f in ipairs(ns.Farms()) do if f.type == "mob" then mobFarm = f; break end end
W.combat = true
check("no macro edits in combat", ns.Macros.Create(mobFarm) == false)
W.combat = false
check("macro created and put on cursor", ns.Macros.Create(mobFarm) == true and W.macros["SHM Target"] and W.pickedUp)
check("herb farms get no macro", ns.Macros.Create(herb) == false)

print("Export codes")
check("base64 round trip", ns.Export.Unbase64(ns.Export.Base64("hello, world!")) == "hello, world!")
for _, s in ipairs({ "", "a", "ab", "abc", "abcd", "\0\255\128" }) do
    check("base64 " .. #s .. " bytes", ns.Export.Unbase64(ns.Export.Base64(s)) == s)
end
local code = saved.code
local json = ns.Export.Unbase64(code:sub(6))
check("code is JSON with farm, spec and counts", json:find('"farm":"' .. farm.id .. '"', 1, true) and json:find('"spec":"Frost"', 1, true)
    and json:find('"kills":2', 1, true) and json:find('"7080":2', 1, true), json:sub(1, 120))
check("code contains no character name or realm", not json:find("Player%-") and not json:find("realm"))
local codes = ns.Export.Collect(false)
check("export collects unexported sessions once", #codes == 1 and #ns.Export.Collect(false) == 0 and #ns.Export.Collect(true) == 1)

print("Farm data")
local ids, okShape, okType = {}, true, true
local VALID = { mob = 1, herb = 1, ore = 1, fish = 1, dungeon = 1 }
for _, f in ipairs(ns.Farms()) do
    if ids[f.id] then okShape = false; print("    duplicate id " .. f.id) end
    ids[f.id] = true
    if not VALID[f.type] then okType = false end
    for _, it in ipairs(f.items or {}) do
        if type(it[1]) ~= "number" or type(it[2]) ~= "number" then okShape = false end
    end
    local p = ns.FarmPrediction(f)
    if type(p) ~= "number" or p < 0 or p ~= math.floor(p) then okShape = false; print("    bad prediction " .. f.id) end
end
check("farm ids unique, items well-formed, predictions are integer copper", okShape)
check("farm types valid", okType)
local counts = {}
for _, f in ipairs(ns.Farms()) do counts[f.type] = (counts[f.type] or 0) + 1 end
check("all five farm types present", counts.mob and counts.herb and counts.ore and counts.fish and counts.dungeon)

print("Slash commands")
SlashCmdList.SHMONEY("price tsm"); check("/shmoney price", ns.db.settings.priceSource == "tsm")
SlashCmdList.SHMONEY("price auto")
SlashCmdList.SHMONEY("gear market"); check("/shmoney gear", ns.db.settings.gearAtVendor == false)
SlashCmdList.SHMONEY("gear vendor")
SlashCmdList.SHMONEY("start " .. farm.id); check("/shmoney start <id>", ns.Session.current and ns.Session.current.farm == farm.id)
SlashCmdList.SHMONEY("discard")
SlashCmdList.SHMONEY("status"); check("/shmoney status prints", W.printed[#W.printed]:find("Sessions saved") ~= nil)
local nBlocked = #(ns.db.blocked or {})
W.Fire("ADDON_ACTION_FORBIDDEN", "OtherAddon", "TargetUnit()")
check("other addons' blocked actions ignored", #(ns.db.blocked or {}) == nBlocked)
W.Fire("ADDON_ACTION_FORBIDDEN", "Shmoney", "PickupMacro()")
check("our blocked action is named in chat", W.printed[#W.printed]:find("PickupMacro") ~= nil and ns.db.lastBlocked.func == "PickupMacro()")
nBlocked = #ns.db.blocked
ns.OnBlockedPopup("ADDON_ACTION_FORBIDDEN", "Shmoney")
check("popup right after the event isn't double-counted", #ns.db.blocked == nBlocked)
W.Tick(5)
ns.OnBlockedPopup("ADDON_ACTION_FORBIDDEN", "Shmoney")
check("popup without the event is still recorded", #ns.db.blocked == nBlocked + 1 and W.printed[#W.printed]:find("popup") ~= nil)
ns.OnBlockedPopup("ADDON_ACTION_FORBIDDEN", "OtherAddon")
check("other addons' popups ignored", #ns.db.blocked == nBlocked + 1)
SlashCmdList.SHMONEY("debug"); check("/shmoney debug shows taint logging state", (W.printed[#W.printed - 1] .. W.printed[#W.printed - 2]):find("taint logging is") ~= nil)
check("/shmoney debug says where to report (Discord or GitHub), not 'send me'", W.printed[#W.printed]:find("Discord") ~= nil and W.printed[#W.printed]:find("github") ~= nil)
SlashCmdList.SHMONEY("debug clear"); check("/shmoney debug clear empties the lists", ns.db.errors == nil and ns.db.blocked == nil)

print("Loot feed")
ns.Session.Start(nil)
local frec = ns.Session.current
local function lootMsg(id, n) W.Fire("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:" .. id .. "::::|h[x]|h|r" .. (n and n > 1 and ("x" .. n) or "") .. ".") end
W.target = { guid = "Creature-0-1-1-1-6556-11", name = "Toxic Horror", dead = true }
W.lootSources = { "Creature-0-1-1-1-6556-11", "Creature-0-1-1-1-6556-11" }
W.Fire("LOOT_OPENED"); W.Fire("CHAT_MSG_MONEY", "You loot 12 Silver"); lootMsg(7080); W.Fire("LOOT_CLOSED")
local fd = ns.Session.Feed(frec, 5)
check("feed: a corpse is one line named after the mob, with coin and items", #fd == 1 and fd[1].src == "Toxic Horror" and fd[1].coin == 1200 and fd[1].items[7080] == 1, fd[1] and fd[1].src)
W.gametime = W.gametime + 5
ns.Session.OnSpellSucceeded("Fishing")
W.target = nil; W.lootSources = { "GameObject-0-1-1-1-180751-1" }
W.Fire("LOOT_OPENED"); lootMsg(21228); W.Fire("LOOT_CLOSED")
fd = ns.Session.Feed(frec, 5)
check("feed: newest first, a catch is labelled Fishing", #fd == 2 and fd[1].src == "Fishing" and fd[1].items[21228] == 1 and fd[2].src == "Toxic Horror", fd[1] and fd[1].src)
check("feed: a looted trunk isn't valued at its average contents", fd[1].hasBox and fd[1].value < ns.PredictValue(21228), fd[1].value)
W.gametime = W.gametime + 5
W.bags = { [21228] = 1 }
W.lootSources = { "Item-0-1-1-1-0000000000AB", "Item-0-1-1-1-0000000000AB" }
W.Fire("LOOT_OPENED"); W.Fire("CHAT_MSG_MONEY", "You loot 1 Gold"); lootMsg(7910); lootMsg(12364)
W.bags = { [21228] = 0 }
W.Fire("LOOT_CLOSED")
fd = ns.Session.Feed(frec, 5)
check("feed: an opened trunk is named after the trunk", fd[1].kind == "box" and fd[1].coin == 10000 and fd[1].items[7910] == 1, fd[1].src)
check("opened trunk isn't counted twice (contents replace it)", frec.items[21228] == nil and frec.items[7910] == 1, tostring(frec.items[21228]))
W.lootSources = nil
ns.Session.Stop(true)

print("Bags")
ns.Session.Start(nil)
W.bagFree = { [0] = { 5, 0 }, [1] = { 10, 8 } } -- 5 general, 10 in a herb bag
local before = #W.printed
W.Fire("BAG_UPDATE_DELAYED")
check("profession bags don't count as free space", ns.Session.bagsFree == 5)
check("no warning with room", #W.printed == before)
W.bagFree = { [0] = { 1, 0 } }; W.Fire("BAG_UPDATE_DELAYED")
check("warns once when bags are almost full", #W.printed == before + 1 and W.printed[#W.printed]:find("almost full") ~= nil, W.printed[#W.printed])
W.Fire("BAG_UPDATE_DELAYED")
check("doesn't repeat the warning", #W.printed == before + 1)
W.bagFree = nil
ns.Session.Stop(true)

print("Zone calibration")
local ids, idx = {}, {}
local row = ns.Calibrate.Row(function(u) if u < 0.5 then return 1411 elseif u < 0.75 then return 1414 end return 1413 end, 0.5, 8, ids, idx, 1414)
check("grid row: zone letters, '.' for no zone/the continent itself", row == "AAAA..BB" and ids[1] == 1411 and ids[2] == 1413, row)

print("Auto-start and idle")
ns.Session.Stop(true)
W.Fire("CHAT_MSG_MONEY", "You loot 5 Silver")
local ar = ns.Session.current
check("first coin with nothing running starts a session", ar ~= nil and ar.auto and ar.coin == 500 and not ar.waiting, ar and ar.farmName)
W.Tick(10)
check("its clock runs right away", ar.active == 10, ar.active)
W.Tick(400)
check("no loot for a while: the clock keeps running", ar.active == 410, ar.active)
W.afk = true; W.Tick(30)
check("AFK: the clock stops, and the idle minutes before it come off", ar.active == 110 and ar.afk, ar.active)
check("AFK: it is not a manual pause", not ar.paused)
W.afk = false; W.Tick(10)
check("AFK: back again, the clock carries on by itself", ar.active == 120 and not ar.afk, ar.active)
ns.Session.TogglePause(); W.afk = true; W.Tick(5); W.afk = false; W.Tick(5)
check("manual pause: coming back from AFK doesn't resume it", ar.paused and ar.active == 120, ar.active)
ns.Session.TogglePause()
-- a bug in the kill check or the tracker must never freeze the clock
local realCheck, realRefresh = ns.Session.CheckTarget, ns.HUD.Refresh
ns.Session.CheckTarget = function() error("boom") end
ns.HUD.Refresh = function() error("bang") end
W.Tick(10)
ns.Session.CheckTarget, ns.HUD.Refresh = realCheck, realRefresh
check("errors elsewhere don't stop the clock", ar.active == 130, ar.active)
check("errors are kept for /shmoney debug", ns.db.errors and #ns.db.errors == 2 and ns.db.errors[1].msg:find("boom") ~= nil,
    ns.db.errors and ns.db.errors[1] and ns.db.errors[1].msg)
ns.db.errors = nil
ns.Session.Stop(true)
ns.Session.OnSpellSucceeded("Fishing"); W.lootSources = { "GameObject-0-1-1-1-1-1" }; W.Fire("LOOT_OPENED")
check("a catch auto-starts a fishing session", ns.Session.current and ns.Session.current.farmType == "fish" and ns.Session.current.gathers.fish == 1)
ns.Session.Stop(true); W.lootSources = nil
-- a bobber can sit in the water 20+ seconds: the catch still counts, and its loot isn't mob loot
ns.Session.Start(ns.FindFarm("fish:floating-wreckage:feralas"))
local fr = ns.Session.current
ns.Session.OnSpellSucceeded("Fishing"); W.Tick(18)
W.lootSources = { "GameObject-0-1-1-1-35591-00001" }; W.Fire("LOOT_OPENED")
check("a catch 18s after the cast counts (loot from the bobber)", fr.gathers.fish == 1, fr.gathers.fish)
check("...and it isn't counted as a kill", fr.kills == 0, fr.kills)
W.Tick(40); W.Fire("LOOT_OPENED")
check("the bobber alone says it's a catch, even long after the cast", fr.gathers.fish == 2, fr.gathers.fish)
ns.Session.OnSpellSucceeded("Fishing"); W.lootSources = { "Creature-0-1-1-1-7106-0000AB01" }; W.Fire("LOOT_OPENED")
check("looting a corpse while your line is out isn't a catch", fr.gathers.fish == 2, fr.gathers.fish)
W.Fire("LOOT_CLOSED"); W.realZone = "Tanaris"; W.lootSources = { "GameObject-0-1-1-1-35591-00002" }; W.Fire("LOOT_OPENED")
check("fishing wreckage in another zone moves the session to that zone's farm", fr.farm == "fish:floating-wreckage:tanaris", fr.farm)
W.realZone = nil; W.lootSources = nil
ns.Session.Stop(true)
-- fast auto loot (Leatrix Plus, ForeverFishing...): LOOT_READY, sometimes no LOOT_OPENED, sometimes no window at all
ns.Session.Start(ns.FindFarm("fish:floating-wreckage:feralas")); fr = ns.Session.current
local function trunkMsg() W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:21228::::|h[Mithril Bound Trunk]|h|r.") end
W.lootSources = { "GameObject-0-1-1-1-35591-00003" }
ns.Session.OnSpellSucceeded("Fishing"); W.Tick(5); W.Fire("LOOT_READY"); W.Fire("LOOT_OPENED"); trunkMsg(); W.Fire("LOOT_CLOSED")
check("fast loot: LOOT_READY + LOOT_OPENED for one catch counts once", fr.gathers.fish == 1, fr.gathers.fish)
ns.Session.OnSpellSucceeded("Fishing"); W.Tick(5); W.Fire("LOOT_READY"); trunkMsg(); W.Fire("LOOT_CLOSED")
check("fast loot: a catch with only LOOT_READY still counts", fr.gathers.fish == 2, fr.gathers.fish)
W.lootSources = nil; W.Tick(2)
ns.Session.OnSpellSucceeded("Fishing"); W.Tick(8); trunkMsg(); W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:3820::::|h[Stranglekelp]|h|r.")
check("no loot window at all: the fished loot still counts one catch", fr.gathers.fish == 3, fr.gathers.fish)
check("...and the loot is tagged as fishing", fr.itemsBy.fish[21228] == 3 and fr.itemsBy.fish[3820] == 1, fr.itemsBy.fish[21228])
W.Tick(10); W.lootSources = { "Creature-0-1-1-1-7106-0000AB09" }; W.Fire("LOOT_READY"); W.Fire("LOOT_OPENED")
W.Fire("CHAT_MSG_LOOT", "You receive loot: |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r."); W.Fire("LOOT_CLOSED"); W.lootSources = nil
check("a corpse after fishing is mob loot, not a catch", fr.gathers.fish == 3 and fr.itemsBy.mob[2589] == 1, fr.gathers.fish)
ns.Session.Stop(true)

print("Farm detection")
W.realZone = "Blasted Lands"
W.target = { guid = "Creature-0-1-1-1-5988-77", name = "Scorpok Stinger", dead = true }
W.Tick(1)
check("killing a farm's main mob picks that farm", ns.Session.current and ns.Session.current.farm == "mob:blasted-lands:scorpok-stinger",
    ns.Session.current and ns.Session.current.farm)
check("the tracker shows what the farm is, not a mob", ns.FarmName(ns.Session.current) == "North Blasted Lands mix", ns.FarmName(ns.Session.current))
check("a merged camp's old id still finds its farm", ns.FindFarm("mob:blasted-lands:ashmane-boar") ~= nil)
ns.Session.Stop(true); W.target = nil
W.realZone = "Feralas"
ns.Session.OnSpellSucceeded("Herb Gathering")
check("a herb gather picks the zone's herb route", ns.Session.current and ns.Session.current.farm == "herb:feralas", ns.Session.current and ns.Session.current.farm)
ns.Session.Stop(true)
W.realZone = "Blasted Lands"
ns.Session.Start(ns.FindFarm("mob:blasted-lands:tainted-scar"))
W.target = { guid = "Creature-0-1-1-1-5988-78", name = "Scorpok Stinger", dead = true }
W.Tick(1)
check("a farm you picked yourself is never changed", ns.Session.current.farm == "mob:blasted-lands:tainted-scar")
ns.Session.Stop(true); W.target = nil; W.realZone = nil

print("Drop data")
ns.db.drops = nil
W.mapID, W.pos = 1448, { 0.412, 0.553 }
local rogue = "Creature-0-1-1-1-7106-0000AA01"
W.target = { guid = rogue, name = "Jadefire Rogue", dead = true }
W.Tick(1)
local d = ns.Drops.DB()
check("a kill is counted per mob id with its name", d.npc[7106] and d.npc[7106].k == 1 and d.npc[7106].n == "Jadefire Rogue")
check("and where it died (map and a 2% cell)", d.npc[7106].m[1448] == 1 and d.npc[7106].g["1448:20:27"] == 1)
W.lootSources = { rogue, rogue }
W.lootSlots = { { link = "|cffffffff|Hitem:7080::::|h[Essence of Water]|h|r" }, { coin = "2 Silver\n5 Copper" } }
W.Fire("LOOT_OPENED"); W.Fire("LOOT_CLOSED")
check("its loot: items, corpses with the item, coin", d.npc[7106].l == 1 and d.npc[7106].i[7080] == 1 and d.npc[7106].p[7080] == 1 and d.npc[7106].c == 205,
    d.npc[7106].c)
W.Fire("LOOT_OPENED"); W.Fire("LOOT_CLOSED")
check("opening the same corpse again doesn't count twice", d.npc[7106].l == 1 and d.npc[7106].k == 1 and d.npc[7106].i[7080] == 1)
local a, b = "Creature-0-1-1-1-7106-0000AA02", "Creature-0-1-1-1-7105-0000AA03"
W.target = nil
W.lootSources = { { a, 2, b, 1 }, { a, 150, b, 40 } }
W.lootSlots = { { link = "|cffffffff|Hitem:7080::::|h[Essence of Water]|h|r" }, { coin = "1 Silver\n90 Copper" } }
W.Fire("LOOT_OPENED"); W.Fire("LOOT_CLOSED")
check("AoE loot is split by corpse", d.npc[7106].l == 2 and d.npc[7106].i[7080] == 3 and d.npc[7106].c == 355 and d.npc[7105].l == 1 and d.npc[7105].i[7080] == 1 and d.npc[7105].c == 40,
    d.npc[7106].c .. " " .. tostring(d.npc[7105] and d.npc[7105].c))
check("a corpse you looted but never targeted still counts as a kill", d.npc[7105].k == 1)
local code = ns.Drops.Code()
local body = code and ns.Export.Unbase64(code:sub(6))
check("drop data exports as its own code, no names but the mobs'", code and code:sub(1, 5) == "SHD1:" and body:find('"7106"') and body:find('"id":"') and not body:find("Tester"), body and body:sub(1, 80))
W.lootSources, W.lootSlots, W.mapID, W.pos = nil, nil, nil, nil
ns.Session.Stop(true)

print("Money and names")
check("Speckled Tastyfish worth its turn-in (20 = ~17s sack), not 0", ns.Prices.Value(19807) == 85, ns.Prices.Value(19807))
check("coins: full form has gold, silver and copper icons", ns.Coins(12345):find("GoldIcon") and ns.Coins(12345):find("CopperIcon") and ns.Coins(12345):sub(1, 1) == "1")
check("coins: 1.6g shows as 1 gold 60 silver", ns.ShortCoins(16000):match("^1|T.-GoldIcon.-|t 60|T.-SilverIcon") ~= nil, ns.ShortCoins(16000))
check("coins: 100g+ shows gold only", not ns.ShortCoins(1234567):find("Silver"), ns.ShortCoins(1234567))
check("coins: under 1g shows silver only", ns.ShortCoins(5234):match("^52|T.-SilverIcon.-|t$") ~= nil, ns.ShortCoins(5234))
check("short farm names drop the zone but keep two-item names", ns.ShortFarmName("Stonescale Eel Swarm (Feralas)") == "Stonescale Eel Swarm"
    and ns.ShortFarmName("Spider's Silk & Poisoned Spider Fang") == "Spider's Silk & Poisoned Spider Fang" and ns.ShortFarmName("Farming in Felwood") == "Farming in Felwood")
check("dungeons use their nicknames", ns.ShortFarmName("Zul'Farrak: full clear at 60") == "ZF: full clear" and ns.ShortFarmName("Dire Maul North: Hunter tribute run") == "DM North: Hunter tribute run"
    and ns.ShortFarmName("Fishing: Stratholme (Eastern Plaguelands)") == "Fishing: Stratholme", ns.ShortFarmName("Zul'Farrak: full clear at 60"))

print("Mob tips")
local bl = ns.FindFarm("mob:blasted-lands:scorpok-stinger")
local stinger = ns.MOBS[5988]
check("mob notes: worth per kill for farm mobs, named", stinger and stinger.v > 0 and stinger.n == "Scorpok Stinger")
check("mob notes: Shadowsworn flagged (stuns, packs)", ns.MOBS[6005] and ns.MOBS[6005].t and ns.MOBS[6005].t:find("stun") ~= nil)
check("verdict: a farm's own mob is 'farm'", ns.Mobs.Verdict("Scorpok Stinger", stinger, bl) == "farm")
check("verdict: a cheap mob next to the farm is 'skip'", ns.Mobs.Verdict("Some Rabbit", { v = 1 }, bl) == "skip")
check("verdict: no farm running, no verdict", ns.Mobs.Verdict("Scorpok Stinger", stinger) == nil)
local tl = ns.Mobs.TooltipLines("Creature-0-1-1-1-6005-0000AB09", "Shadowsworn Thug")
check("tooltip: worth and a warning", #tl == 2 and tl[1][1]:find("a kill") and tl[2][1]:find("Careful"), tl[1] and tl[1][1])

print("Map loop and routes")
W.mapID = 1419; W.pos = { 0.10, 0.10 }
ns.Map.SetFarm(bl)
local pts = ns.Map.Points(bl)
check("map: a farm's spots are the loop", pts and #pts == #bl.spots)
local p1 = pts[1]
W.pos = { p1[1] / 100, p1[2] / 100 }; ns.Map.nextIndex = 1; W.Tick(1)
check("map: reaching the next spot marks it checked and moves on", ns.Map.visited[1] and ns.Map.nextIndex == 2, ns.Map.nextIndex)
check("map: a checked spot is dim until its respawn", ns.Map.Dim(1, bl) > 0.5)
W.pos = { 0.99, 0.99 }; W.Tick(400)
check("map: ...and due again after it", ns.Map.Dim(1, bl) == 0)
-- a coastline of pools is an open path: out to the end, then back
local coast = ns.FindFarm("fish:floating-wreckage:feralas")
check("map: Feralas wreckage is an open path along the coast", coast.openPath == true)
ns.Map.SetFarm(coast)
local cp, n = ns.Map.Points(coast), #coast.spots
ns.Map.nextIndex, ns.Map.dir = n - 1, 1
W.pos = { cp[n - 1][1] / 100, cp[n - 1][2] / 100 }; W.Tick(1)
check("map: open path moves on to the last spot", ns.Map.nextIndex == n, ns.Map.nextIndex)
W.pos = { cp[n][1] / 100, cp[n][2] / 100 }; W.Tick(1)
check("map: ...and turns round there instead of jumping to spot 1", ns.Map.nextIndex == n - 1 and ns.Map.dir == -1, ns.Map.nextIndex)
local ordered = true
for i = 2, n do if math.abs(cp[i][2] - cp[i - 1][2]) > 6 then ordered = false end end
check("map: generated spots follow the coast (no big jumps)", ordered)
ns.Map.SetFarm(bl)
-- record a loop: out east, north, back west to the start
W.pos = { 0.40, 0.40 }
ns.Route.Start(bl)
local path = { {0.40,0.40},{0.42,0.40},{0.44,0.40},{0.46,0.40},{0.48,0.40},{0.50,0.40},{0.50,0.42},{0.50,0.44},{0.50,0.46},{0.48,0.46},{0.46,0.46},{0.44,0.46},{0.42,0.46},{0.40,0.46},{0.40,0.44},{0.40,0.42},{0.4005,0.4005} }
for _, p in ipairs(path) do W.pos = p; W.Tick(5) end
local saved = ns.Route.For(bl.id)
check("route: back at the start closes and saves the loop", saved and ns.Route.Recording() == nil and #saved.pts >= 4, saved and #saved.pts)
check("route: straight runs are simplified to their corners", saved and #saved.pts <= 8, saved and #saved.pts)
check("route: the map follows your route instead of the farm's spots", select(3, ns.Map.Points(bl)) == true)
ns.Route.Clear(bl.id)
check("route: delete brings the farm's spots back", select(3, ns.Map.Points(bl)) == false)
ns.Map.SetFarm(nil); W.mapID, W.pos = nil, nil

print("Guild leaderboard")
W.guild = "Shmoney Gang"
check("week number: Tuesday 15:00 UTC starts a new week", ns.Guild.Week(486000 + 604800) == 1 and ns.Guild.Week(486000 + 604799) == 0)
local msgs = ns.Guild.Encode({ week = 9, class = "MAGE", wb = 500000, wbf = "mob:a", wt = 900000, ws = 7200, at = 2000000, as = 36000, ab = 600000, abf = "mob:b", farms = { ["mob:a"] = 500000, ["fish:b"] = 300000 } })
check("guild: every message fits WoW's 255 bytes", (function() for _, m in ipairs(msgs) do if #m > 254 then return false end end return #msgs == 2 end)())
local st = {}
for _, m in ipairs(msgs) do ns.Guild.Receive(m, "Bob-Realm", st) end
check("guild: summary + per-farm bests arrive", st["Bob"] and st["Bob"].wb == 500000 and st["Bob"].farms["fish:b"] == 300000 and st["Bob"].class == "MAGE")
for _, m in ipairs(msgs) do ns.Guild.Receive(m, "Tester Forever", st) end
check("guild: your own broadcast coming back isn't a second you (any realm format)", st["Tester"] == nil and st["Tester Forever"] == nil)
check("guild: dungeon sessions are named", ns.FarmNameByID("instance:289") == "Scholomance" and ns.FarmNameByID("instance:229:ubrs") == "Upper Blackrock Spire"
    and ns.FarmNameByID("instance:99999") == "Dungeon 99999" and ns.FarmNameByID("custom") == nil)
ns.Guild.Receive("X|1", "Bob-Realm", st)
check("guild: opting out drops you from their boards", st["Bob-Realm"] == nil)
local gs = ns.Guild.Store()
for _, m in ipairs(ns.Guild.Encode({ week = ns.Guild.Week(), class = "ROGUE", wb = 9000000, wbf = "mob:blasted-lands:scorpok-stinger", wt = 1, ws = 1, at = 5, as = 5, ab = 9000000, farms = { ["mob:blasted-lands:scorpok-stinger"] = 9000000 } })) do ns.Guild.Receive(m, "Ann-Realm", gs) end
for _, m in ipairs(ns.Guild.Encode({ week = ns.Guild.Week() - 1, class = "WARRIOR", wb = 99000000, wt = 99000000, ws = 99, at = 99000000, as = 99, ab = 99000000, farms = {} })) do ns.Guild.Receive(m, "Old-Realm", gs) end
local wk = ns.Guild.Table("week", "gph")
check("leaderboard: this week by best g/h, highest first, realm dropped", wk[1] and wk[1].name == "Ann" and wk[1].gph == 9000000, wk[1] and wk[1].name)
check("leaderboard: last week's numbers don't show this week", (function() for _, r in ipairs(wk) do if r.name == "Old" then return false end end return true end)())
local all = ns.Guild.Table("all", "farmed")
check("leaderboard: all time keeps them, sorted by farmed", all[1].name == "Old" and all[1].farmed == 99000000)
check("leaderboard: every row has g/h, farmed and hours", all[1].gph and all[1].farmed and all[1].secs ~= nil)
check("leaderboard: filter by player", #ns.Guild.Table("all", "gph", "ann") == 1)
local byFarm = ns.Guild.Table("all", "gph", "long soft")
check("leaderboard: filter by farm shows each player's best on it", #byFarm == 0)
local sc = ns.Guild.Table("all", "gph", ns.FindFarm("mob:blasted-lands:scorpok-stinger").name:sub(1, 12))
check("leaderboard: farm filter keeps who farmed it", sc[1] and sc[1].name == "Ann" and sc[1].gph == 9000000, sc[1] and sc[1].name)
W.sent = {}
ns.Guild.SetSharing(false)
check("guild: sharing off tells the guild", W.sent[1] and W.sent[1].msg == "X|1" and W.sent[1].chan == "GUILD")
W.sent = {}; ns.Guild.Broadcast(true)
check("guild: sharing off sends nothing", #W.sent == 0)
ns.Guild.SetSharing(true)
check("guild: sharing on sends your summary", W.sent[1] and W.sent[1].msg:sub(1, 2) == "S|")
W.sent = {}; ns.Guild.Receive("R|1", "Tester-Realm", gs)
check("guild: your own request (Name-Realm) isn't answered", #W.sent == 0, #W.sent)
W.guild = nil

-- untested leads
do
    local n, ok = 0, true
    for _, f in ipairs(ns.FARMS) do
        if f.untested then n = n + 1; ok = ok and f.type == "mob" and f.spots and #f.spots > 0 and f.map ~= nil and (f.untestedNote or "") ~= "" end
    end
    check("untested: leads are in the farm list with spots, a map and a note", n >= 4 and ok, n)
    local w = ns.FindFarm("mob:dustwallow-marsh:wyrmbog-whelps")
    check("untested: whelp camp predicts something", w and (ns.FarmPrediction(w) or 0) > 0)
    check("untested: tested-out whirlwind loop is gone", ns.FindFarm("mob:desolace:whirlwinds") == nil)
end

SlashCmdList.SHMONEY("autostart off")
W.Fire("CHAT_MSG_MONEY", "You loot 5 Silver")
check("autostart off: nothing starts", ns.Session.current == nil)
SlashCmdList.SHMONEY("autostart on")

W.done()
