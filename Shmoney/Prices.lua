-- Shmoney: what an item is worth to you. Selectable source, default priority:
-- TSM (region sale average) -> Auctionator (latest scan) -> vendor. AH values are net of the
-- AH cut and never below the vendor price. Gear and soulbound items count at vendor price by default.
-- Grey (junk) items always count at vendor price: their AH "sales" are mostly RMT gold transfers
-- (e.g. Sleek Bat Pelt showing a 46g region sale average for a 12s vendor item).
-- In auto mode, when both TSM and Auctionator have a price, the lower one wins, so one inflated
-- source can't blow up a farm's value.
local ADDON, ns = ...
local P = {}
ns.Prices = P

local cache, CACHE_SECS = {}, 60

-- WoW lookups, replaced in tests.
P.env = {
    now = function() return GetTime and GetTime() or 0 end,
    tsm = function(source, itemID)
        if not (TSM_API and TSM_API.GetCustomPriceValue) then return nil end
        local ok, v = pcall(TSM_API.GetCustomPriceValue, source, "i:" .. itemID)
        if ok and type(v) == "number" and v > 0 then return v end
        return nil
    end,
    auctionator = function(itemID)
        if not (Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID) then return nil end
        local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON, itemID)
        if ok and type(v) == "number" and v > 0 then return v end
        return nil
    end,
    -- returns vendorSell, classID, equipLoc, bindType, quality (nil values while the item isn't cached)
    itemInfo = function(itemID)
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        if not getInfo then return nil end
        local name, _, quality, _, _, _, _, _, equipLoc, _, sell, classID, _, bindType = getInfo(itemID)
        if not name then
            local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
            if instant then
                local _, _, _, eq, _, cls = instant(itemID)
                return nil, cls, eq, nil
            end
            return nil
        end
        return sell, classID, equipLoc, bindType, quality
    end,
}

function P.HasTSM() return TSM_API ~= nil and TSM_API.GetCustomPriceValue ~= nil end
function P.HasAuctionator() return Auctionator ~= nil and Auctionator.API ~= nil and Auctionator.API.v1 ~= nil end

function P.InvalidateCache() cache = {} end

local function settings() return ns.db.settings end

-- Market price (gross, before the AH cut) from the configured source order.
function P.Market(itemID)
    local s = settings()
    local mode = s.priceSource or "auto"
    if mode == "vendor" then return nil end
    if mode == "auto" or mode == "tsm" then
        local v = P.env.tsm(s.tsmSource or "DBRegionSaleAvg", itemID)
        if not v and s.tsmFallback and s.tsmFallback ~= "" then v = P.env.tsm(s.tsmFallback, itemID) end
        if v then
            if mode == "auto" then
                local a = P.env.auctionator(itemID)
                if a and a < v then return a, "Auctionator" end
            end
            return v, "TSM"
        end
        if mode == "tsm" then return nil end
    end
    local v = P.env.auctionator(itemID)
    if v then return v, "Auctionator" end
    return nil
end

-- How many of this item sell per day across the region: TSM live data, else the snapshot taken when the
-- farm/craft data was generated. nil = unknown (then no slow-seller discount is applied).
function P.SoldPerDay(itemID)
    local s = P.env.tsm("DBRegionSoldPerDay", itemID)
    if s and s > 1000 then s = s / 1000 end -- some TSM builds return the value x1000
    if not s then s = (ns.ITEM_SOLD and ns.ITEM_SOLD[itemID]) or nil end
    return s
end

-- Slow sellers are worth less than their price tag: you'd have to undercut to move them, or wait.
-- Days to sell one = 1 / sold-per-day. Anything that sells at least daily keeps its full price; after that
-- each extra day of waiting costs `k` of the price (k by your patience setting). Examples at "normal":
-- 1 sold/day -> 100%, 1 every 5 days -> ~68%, 1 every 10 days -> ~48%, 1 every 30 days -> ~22%.
P.PATIENCE = { quick = 0.25, normal = 0.12, patient = 0.05 }
function P.Liquidity(itemID)
    local sold = P.SoldPerDay(itemID)
    if not sold then return 1, nil end
    local days = 1 / math.max(sold, 0.02)
    if days <= 1 then return 1, days end
    local k = P.PATIENCE[settings().sellPatience or "normal"] or P.PATIENCE.normal
    return 1 / (1 + k * (days - 1)), days
end

-- Value of one unit to the player in copper (integer), plus a source label.
-- Items with no market or vendor price that still pay out when you turn them in (copper each).
ns.TURN_IN = ns.TURN_IN or {
    [19807] = 85, -- Speckled Tastyfish: 20 buy a Hefty Sack of Coins (~17s) at the Fishing Extravaganza
}

function P.Value(itemID)
    if not itemID then return 0, "none" end
    local now = P.env.now()
    local c = cache[itemID]
    if c and now - c.t < CACHE_SECS then return c.v, c.src end
    local s = settings()
    local sell, classID, equipLoc, bindType, quality = P.env.itemInfo(itemID)
    local vendor = sell or (ns.ITEM_SELL and ns.ITEM_SELL[itemID]) or 0
    local v, src = vendor, "vendor"
    local isGear = (classID == 2 or classID == 4) and equipLoc ~= nil and equipLoc ~= ""
    local bound = bindType == 1
    local junk = quality == 0 or (ns.FARM_JUNK and ns.FARM_JUNK[itemID])
    if not junk and not ((isGear or bound) and s.gearAtVendor ~= false) then
        local m, msrc = P.Market(itemID)
        if m then
            local f, days = P.Liquidity(itemID)
            local net = math.floor(m * (100 - (s.ahCutPct or 5)) / 100 * f)
            if net > v then v, src = net, (f < 0.99 and (msrc .. ", slow seller ~" .. math.floor(days + 0.5) .. "d/sale") or msrc) end
        end
    end
    local turnIn = ns.TURN_IN[itemID]
    if turnIn and turnIn > v then v, src = turnIn, "turn-in" end
    v = math.floor(v)
    -- don't cache an unknown vendor price for long: the item may just not be loaded yet
    cache[itemID] = { v = v, src = src, t = (sell == nil and v == 0) and (now - CACHE_SECS + 5) or now }
    return v, src
end

-- Breakdown of a table { [itemID] = count }: value at AH price, value at vendor price (items with no
-- usable market price), and the "vendor floor" = what everything is worth if you vendor it all.
function P.Breakdown(counts)
    local ah, vendor, floor, n = 0, 0, 0, 0
    for id, c in pairs(counts or {}) do
        id = tonumber(id)
        local v, src = P.Value(id)
        if src == "vendor" then vendor = vendor + v * c else ah = ah + v * c end
        floor = floor + ((P.env.itemInfo(id)) or 0) * c
        n = n + c
    end
    return { ah = math.floor(ah), vendor = math.floor(vendor), floor = math.floor(floor), items = n }
end

-- Value of a table { [itemID] = count } in copper.
function P.ValueOf(counts)
    local total = 0
    for id, n in pairs(counts or {}) do total = total + P.Value(tonumber(id)) * n end
    return math.floor(total)
end
