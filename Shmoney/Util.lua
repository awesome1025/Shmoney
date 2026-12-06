-- Shmoney: pure helpers (no WoW API calls). All money is integer copper.
local _, ns = ...

ns.COPPER_PER_SILVER = 100
ns.COPPER_PER_GOLD = 10000
ns.INF = math.huge

-- Standard reputation thresholds (absolute reputation value where the standing begins).
ns.REP_THRESHOLDS = {
    Hated = -42000, Hostile = -6000, Unfriendly = -3000, Neutral = 0,
    Friendly = 3000, Honored = 9000, Revered = 21000, Exalted = 42000,
}
ns.REP_ORDER = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }

function ns.NormalizeStanding(s)
    if type(s) ~= "string" then return nil end
    local l = s:lower()
    for _, name in ipairs(ns.REP_ORDER) do
        if name:lower() == l then return name end
    end
    return nil
end

local floor, ceil, abs = math.floor, math.ceil, math.abs

-- Integer-safe ceil(a * num / den) for non-negative integers.
function ns.CeilMulDiv(a, num, den)
    if a <= 0 then return 0 end
    return floor((a * num + den - 1) / den)
end

-- 12345 -> "1g 23s 45c"; negative values get a leading "-". nil -> "?"
function ns.FormatMoney(copper)
    if copper == nil then return "?" end
    if copper == ns.INF then return "inf" end
    local sign = copper < 0 and "-" or ""
    copper = abs(floor(copper + 0.5))
    local g = floor(copper / 10000)
    local s = floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return sign .. table.concat(parts, " ")
end

-- Accepts "1g2s3c", "1g 2s", "9s", "65s", "3.5g" (only g may be fractional), or a bare
-- integer meaning copper. Returns integer copper or nil.
function ns.ParseMoney(text)
    if type(text) == "number" then return floor(text) end
    if type(text) ~= "string" then return nil end
    local t = text:lower():gsub("%s+", "")
    if t == "" then return nil end
    if t:match("^%d+$") then return tonumber(t) end
    local total, matched = 0, false
    local rest = t:gsub("(%d+%.?%d*)([gsc])", function(num, unit)
        local n = tonumber(num)
        if not n then return nil end
        if unit == "g" then total = total + n * 10000
        elseif unit == "s" then total = total + n * 100
        else total = total + n end
        matched = true
        return ""
    end)
    if not matched or rest ~= "" then return nil end
    return floor(total + 0.5)
end

-- "|cff..|Hitem:12345:...|h[Name]|h|r", "item:12345", "12345" -> 12345
function ns.ParseItemID(text)
    if type(text) == "number" then return text end
    if type(text) ~= "string" then return nil end
    local id = text:match("item:(%d+)") or text:match("^%s*(%d+)%s*$")
    return id and tonumber(id) or nil
end

function ns.FormatAge(seconds)
    if seconds == nil then return "never" end
    if seconds < 0 then seconds = 0 end
    if seconds < 90 then return floor(seconds) .. "s" end
    if seconds < 5400 then return floor(seconds / 60) .. "m" end
    if seconds < 172800 then return floor(seconds / 3600) .. "h" end
    return floor(seconds / 86400) .. "d"
end

-- ROI in percent (float, display only). nil when investment is zero/unknown.
function ns.ROI(profit, investment)
    if not profit or not investment or investment <= 0 then return nil end
    return profit * 100 / investment
end

function ns.FormatPct(p)
    if p == nil then return "-" end
    return string.format("%.0f%%", p)
end

-- 3725 -> "1:02:05"
function ns.FormatDuration(secs)
    secs = floor(secs or 0)
    return string.format("%d:%02d:%02d", floor(secs / 3600), floor(secs / 60) % 60, secs % 60)
end

-- Short money for tables: 123456 -> "12.3g", 950 -> "9s"
function ns.ShortMoney(copper)
    if copper == nil then return "-" end
    if copper >= 100000 then return string.format("%.0fg", copper / 10000) end
    if copper >= 10000 then return string.format("%.1fg", copper / 10000) end
    if copper >= 100 then return string.format("%ds", floor(copper / 100)) end
    return string.format("%dc", floor(copper))
end

-- Money with WoW's coin icons (sized to the text). ns.Coins = full (1g 23s 45c), ns.ShortCoins = compact:
-- 100g+ gold only, 1g+ gold and silver, under 1g silver only, under 1s copper.
local ICON = {
    g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
    s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
    c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
ns.GOLD_ICON = ICON.g
local function coins(copper, short)
    if copper == nil then return short and "-" or "?" end
    if copper == ns.INF then return "inf" end
    local sign = copper < 0 and "-" or ""
    copper = abs(floor(copper + 0.5))
    local g, s, c = floor(copper / 10000), floor((copper % 10000) / 100), copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. ICON.g end
    if s > 0 and not (short and g >= 100) then parts[#parts + 1] = s .. ICON.s end
    if (c > 0 and not (short and (g > 0 or s > 0))) or #parts == 0 then parts[#parts + 1] = c .. ICON.c end
    return sign .. table.concat(parts, " ")
end
function ns.Coins(copper) return coins(copper, false) end
function ns.ShortCoins(copper) return coins(copper, true) end
-- For narrow list columns: 10g and up in whole gold only (79g), below that like ShortCoins.
function ns.ListCoins(copper)
    if copper and copper >= 100000 then return coins(floor(copper / 10000 + 0.5) * 10000, true) end
    return coins(copper, true)
end
-- "0.4", "3.2", "57": sales per day keep a decimal below 10 (0.1 a day and 0.5 a day are very different)
function ns.FormatPerDay(n)
    if n == nil then return nil end
    if n < 10 then return string.format("%.1f", n) end
    return string.format("%.0f", n)
end
-- cooldown hours -> "10 min", "23h", "47h"
function ns.FormatCooldown(h)
    if not h then return nil end
    if h < 1 then return floor(h * 60 + 0.5) .. " min" end
    return floor(h + 0.5) .. "h"
end

-- What players call the dungeons.
local DUNGEON_NICK = {
    ["Blackrock Depths"] = "BRD", ["Lower Blackrock Spire"] = "LBRS", ["Upper Blackrock Spire"] = "UBRS", ["Blackrock Spire"] = "BRS",
    ["Dire Maul"] = "DM", ["Zul'Farrak"] = "ZF", ["Maraudon"] = "Mara", ["Uldaman"] = "Ulda", ["Razorfen Downs"] = "RFD",
    ["Razorfen Kraul"] = "RFK", ["Scarlet Monastery"] = "SM", ["Stratholme"] = "Strat", ["Scholomance"] = "Scholo",
    ["The Temple of Atal'Hakkar"] = "ST", ["Sunken Temple"] = "ST", ["Shadowfang Keep"] = "SFK", ["Wailing Caverns"] = "WC",
    ["Gnomeregan"] = "Gnomer", ["Blackfathom Deeps"] = "BFD", ["The Stockade"] = "Stocks", ["Ragefire Chasm"] = "RFC",
}
-- Short names for lists and the tracker; the full name stays on the farm card and in tooltips.
-- "Scorpok Stinger & Black Slayer" -> "Scorpok Stinger", "Stonescale Eel Swarm (Feralas)" -> "Stonescale Eel Swarm",
-- "Zul'Farrak: full clear at 60" -> "ZF: full clear", "Dire Maul North: Hunter tribute run" -> "DM North: Hunter tribute run".
function ns.ShortFarmName(name)
    if not name then return "?" end
    local s = name:gsub("%s*%b()%s*$", ""):gsub("%s+&%s.*$", ""):gsub(" at 60$", "")
    for full, nick in pairs(DUNGEON_NICK) do
        if s:sub(1, #full) == full and (s:sub(#full + 1, #full + 1) == ":" or s:sub(#full + 1, #full + 1) == " ") then
            s = nick .. s:sub(#full + 1); break
        end
    end
    return s ~= "" and s or name
end

function ns.ShallowCopy(t)
    local r = {}
    for k, v in pairs(t) do r[k] = v end
    return r
end
