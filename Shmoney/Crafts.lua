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

-- Can this character craft it? (has the profession at the needed skill)
function C.CanCraft(c)
    local skill = ns.ProfessionSkill(SKILL_NAME[c.p] or c.p)
    return skill ~= nil and skill >= (c.r or 0)
end
