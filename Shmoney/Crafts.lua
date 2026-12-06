-- Shmoney: craft flips. Prices every recipe live: reagents at the cheaper of vendor (with Bartering) and AH,
-- the result at AH (net of the cut) and at vendor. Finds cheap AH flips and crafts that sell to a vendor for
-- more than their materials cost.
local _, ns = ...
local C = {}
ns.Crafts = C

C.PROFESSIONS = { "Alchemy", "Blacksmithing", "Engineering", "Leatherworking", "Tailoring", "Cooking", "First Aid", "Smelting", "Enchanting" }
C.SHORT = { Alchemy = "Alch", Blacksmithing = "BS", Engineering = "Eng", Leatherworking = "LW", Tailoring = "Tail",
    Cooking = "Cook", ["First Aid"] = "Aid", Smelting = "Smelt", Enchanting = "Ench" }
local SKILL_NAME = { Smelting = "Mining" }

function C.List() return ns.CRAFTS or {} end
function C.Name(id) return (GetItemInfo and GetItemInfo(id)) or (ns.CRAFT_NAMES and ns.CRAFT_NAMES[id]) or ns.FARM_ITEM_NAMES[id] or ("item " .. id) end
function C.Title(c) return c.sn or C.Name(c.i) end

local function vendorSell(id)
    local sell = ns.Prices.env.itemInfo(id)
    return sell or (ns.ITEM_SELL and ns.ITEM_SELL[id]) or 0
end

-- What one reagent costs you: the cheaper of a vendor (minus Bartering) and the AH. nil = no price known.
function C.MatCost(id)
    local best, src
    local v = ns.CRAFT_VENDOR and ns.CRAFT_VENDOR[id]
    if v then
        best, src = math.floor(v * (1 - 0.05 * ns.Legacy.Rank("bartering")) + 0.5), "vendor"
    end
    local m = ns.Prices.Market(id)
    if m and (not best or m < best) then best, src = m, "AH" end
    return best, src
end

-- Full evaluation of a recipe at current prices.
function C.Evaluate(c)
    local cost, missing = 0, false
    for _, m in ipairs(c.m) do
        local each = C.MatCost(m[1])
        if not each then missing = true else cost = cost + each * m[2] end
    end
    local cut = (100 - (ns.db.settings.ahCutPct or 5)) / 100
    local market = ns.Prices.Market(c.i)
    local ah = market and math.floor(market * cut * c.c) or nil
    local vendor = math.floor(vendorSell(c.i) * c.c)
    local best = math.max(ah or 0, vendor)
    local sold = ns.Prices.SoldPerDay(c.i)
    return {
        cost = (not missing) and math.floor(cost) or nil, ah = ah, vendor = vendor,
        profit = (not missing) and (best - cost) or nil,
        vendorProfit = (not missing) and (vendor - cost) or nil,
        sold = sold or c.sd,
    }
end

-- ------------------------------------------------------------------ where to get things
-- Generated lists: {name, zone, x, y, uiMap, side A/H/N, limited stock}. Pick one you can use (your faction or
-- neutral), in your current zone if there is one.
local function mySide() return (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A" end
function C.PickVendor(list)
    if not list then return nil end
    local side, zone, pick = mySide(), (GetRealZoneText and GetRealZoneText()) or "", nil
    for _, v in ipairs(list) do
        if v[6] == side or v[6] == "N" then
            if v[2] == zone then return v end
            pick = pick or v
        end
    end
    return pick
end
-- a vendor/mob entry as a target for ns.Waypoint
function C.Spot(name, zone, x, y, map)
    if x and y and map then return { name = name, zone = zone, x = x, y = y, map = map } end
end

-- Where the recipe comes from: lines of text, plus a spot to put a waypoint on (or nil).
function C.Source(c)
    if c.s == 19566 then return { "Use a Salt Shaker (engineers make it, or buy one on the AH)" } end
    if not c.rec then return { "Any " .. c.p .. " trainer" } end
    local s = ns.CRAFT_SOURCES and ns.CRAFT_SOURCES[c.rec]
    if not s then return { C.Name(c.rec) .. " - source unknown" } end
    local L, spot = {}, nil
    local v = C.PickVendor(s.v)
    if v then
        L[#L + 1] = string.format("Sold by %s, %s %.0f, %.0f%s", v[1], v[2], v[3], v[4], v[7] == 1 and " (limited stock)" or "")
        spot = C.Spot(v[1], v[2], v[3], v[4], v[5])
    elseif s.v then
        L[#L + 1] = "Sold by a " .. (s.v[1][6] == "A" and "Alliance" or "Horde") .. " vendor"
    end
    for i, d in ipairs(s.d or {}) do
        if i > 2 then break end
        L[#L + 1] = string.format("Drops from %s (%s%%, %s)", d[1], d[2] >= 0.1 and string.format("%.1f", d[2]) or "<0.1", d[3])
        spot = spot or C.Spot(d[1], d[3], d[4], d[5], d[6])
    end
    if s.w then L[#L + 1] = string.format("World drop from level %d-%d mobs", s.w[1], s.w[2]) end
    if s.q then L[#L + 1] = "Quest reward: " .. s.q end
    return L, spot
end

-- Reagents that are cheapest from a vendor, with the vendor to go to: { {id, vendorEntry}, ... }
function C.VendorMats(c)
    local out = {}
    for _, m in ipairs(c.m) do
        local _, src = C.MatCost(m[1])
        if src == "vendor" then out[#out + 1] = { m[1], C.PickVendor(ns.CRAFT_MAT_VENDORS and ns.CRAFT_MAT_VENDORS[m[1]]) } end
    end
    return out
end

-- Can this character craft it? (has the profession at the needed skill)
function C.CanCraft(c)
    local skill = ns.ProfessionSkill(SKILL_NAME[c.p] or c.p)
    return skill ~= nil and skill >= (c.r or 0)
end
