-- Shmoney: mob tips. Hover a mob to see what a kill is worth and what it does to you (stuns, kicks...).
-- While a farm is running, its mobs get a coin on their nameplate, so you know what to kill, and mobs
-- that pay much less than the farm's average say "skip". Data: ns.MOBS from the farm generator.
local _, ns = ...
local M = {}
ns.Mobs = M

local COIN = "Interface\\Icons\\INV_Misc_Coin_01"
local WARN = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"
M.SKIP_SHARE = 0.5 -- a kill worth under half the farm's average kill is a skip

local function enabled() return ns.db and ns.db.settings.mobTips ~= false end

-- npc id and its notes from a unit GUID
function M.Lookup(guid)
    local kind, id = ns.Drops.ParseGUID(guid)
    if kind ~= "Creature" or not id then return nil end
    return id, ns.MOBS and ns.MOBS[id]
end

-- Notes by mob name (the farm lists use names). Names are shared by a few mobs; the first one wins.
local byName
function M.ByName(name)
    if not byName then
        byName = {}
        -- names come from the generator's farm lists; ns.MOBS has ids only, so map ids through the drop data names
        for id, d in pairs(ns.MOBS or {}) do if d.n then byName[d.n] = byName[d.n] or d end end
    end
    return byName[name]
end

-- The running session's farm when it's a mob farm (and you're in its zone).
local function activeFarm()
    local rec = ns.Session and ns.Session.current
    local f = rec and ns.FindFarm(rec.farm)
    if not (f and f.type == "mob") then return nil end
    local zone = GetRealZoneText and GetRealZoneText()
    if zone and zone ~= "" and zone ~= f.zone then return nil end
    return f
end

-- Average value of one kill on a farm (model, at your prices).
function M.FarmKillValue(f)
    if not (f and (f.perHour or 0) > 0) then return nil end
    return (ns.FarmPrediction(f) or 0) / f.perHour
end

-- "farm" (on the running farm's kill list), "skip" (pays under half its average kill), or nil.
function M.Verdict(name, data, f)
    f = f or activeFarm()
    if not f then return nil end
    for _, m in ipairs(f.mobs or {}) do if m == name then return "farm" end end
    local avg = M.FarmKillValue(f)
    if data and avg and avg > 0 and (data.v or 0) < avg * M.SKIP_SHARE then return "skip" end
    return nil
end

-- Tooltip lines for a mob: { {text, r, g, b}, ... }
function M.TooltipLines(guid, name)
    local id, data = M.Lookup(guid)
    if not id or not data then return {} end
    local L = {}
    local verdict = M.Verdict(name, data)
    local worth = ns.ShortCoins(data.v or 0)
    if verdict == "farm" then
        L[#L + 1] = { "|T" .. COIN .. ":0|t Shmoney: farm this - about " .. worth .. " a kill", 0.25, 1, 0.25 }
    elseif verdict == "skip" then
        L[#L + 1] = { "Shmoney: skip - about " .. worth .. " a kill, under half this farm's average", 1, 0.55, 0.2 }
    else
        L[#L + 1] = { "Shmoney: about " .. worth .. " a kill", 0.7, 0.7, 0.7 }
    end
    if data.t then L[#L + 1] = { "Careful: " .. data.t, 1, 0.5, 0.1 } end
    return L
end

local function onTooltipUnit(tt)
    if not tt or not tt.GetUnit then return end
    local _, unit = tt:GetUnit()
    unit = ns.Open(unit)
    local Q = ns.UnitQ
    if unit then ns.Drops.Learn(Q(UnitGUID, unit), Q(UnitName, unit)) end -- names the loot feed in dungeons
    if not enabled() then return end
    if not unit or Q(UnitIsPlayer, unit) ~= false or not Q(UnitCanAttack, "player", unit) then return end
    local guid, name = Q(UnitGUID, unit), Q(UnitName, unit)
    if not guid then return end
    for _, l in ipairs(M.TooltipLines(guid, name)) do tt:AddLine(l[1], l[2], l[3], l[4], true) end
    tt:Show()
end

-- ------------------------------------------------------------------ nameplates
local function plateFor(unit)
    return C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
end

function M.UpdatePlate(unit)
    ns.Drops.Learn(ns.UnitQ(UnitGUID, unit), ns.UnitQ(UnitName, unit)) -- names the loot feed in dungeons
    local plate = plateFor(unit)
    if not plate then return end
    local icon = plate.ShmoneyIcon
    local show, tex
    local Q = ns.UnitQ
    if enabled() and Q(UnitCanAttack, "player", unit) and Q(UnitIsDead, unit) == false then
        local _, data = M.Lookup(Q(UnitGUID, unit))
        local f = activeFarm()
        if f then
            local v = M.Verdict(Q(UnitName, unit), data, f)
            if v == "farm" then show, tex = true, COIN
            elseif data and data.t then show, tex = true, WARN end
        end
    end
    if not show then if icon then icon:Hide() end return end
    if not icon then
        icon = plate:CreateTexture(nil, "OVERLAY")
        icon:SetSize(16, 16)
        icon:SetPoint("RIGHT", plate, "LEFT", 4, 0)
        plate.ShmoneyIcon = icon
    end
    icon:SetTexture(tex)
    icon:Show()
end

function M.HidePlate(unit)
    local plate = plateFor(unit)
    if plate and plate.ShmoneyIcon then plate.ShmoneyIcon:Hide() end
end

-- Redraw every visible plate (session started/stopped, zone changed).
function M.RefreshPlates()
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
        if unit then M.UpdatePlate(unit) elseif plate.ShmoneyIcon then plate.ShmoneyIcon:Hide() end
    end
end

-- ------------------------------------------------------------------ hooks
function M.Init()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt) if tt == GameTooltip then ns.Safe("mob tooltip", onTooltipUnit, tt) end end)
    elseif GameTooltip and GameTooltip.HookScript then
        GameTooltip:HookScript("OnTooltipSetUnit", function(tt) ns.Safe("mob tooltip", onTooltipUnit, tt) end)
    end
    local f = CreateFrame("Frame")
    for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, event, unit)
        if event == "NAME_PLATE_UNIT_ADDED" then ns.Safe("nameplate", M.UpdatePlate, unit) else ns.Safe("nameplate", M.HidePlate, unit) end
    end)
end
