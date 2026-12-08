-- Shmoney: WoW Forever legacy perks, layering and farm requirements.
-- The game has no API for legacy perk ranks, so you set yours once (Legacy button or /shmoney legacy).
-- Per-rank values from the community perk lists (warcrafttavern, forg.gg); Luremaster 2 = 50% confirmed in game.
local _, ns = ...
local L = {}
ns.Legacy = L

L.PERKS = {
    { key = "bountifulHarvest", name = "Bountiful Harvest", max = 5, per = 20,
      text = "+%d%% scarce materials from Mining, Herbalism and Skinning (gems, Arcane Crystal, rare leathers)", affects = true },
    { key = "luremaster", name = "Luremaster", max = 2, per = 25,
      text = "+%d%% chance of an extra catch while a lure is on", affects = true },
    { key = "bartering", name = "Bartering", max = 2, per = 5,
      text = "-%d%% vendor buy prices (lures, ammo, reagents) - not counted in farm values" },
    { key = "masterChef", name = "Master Chef", max = 5, per = 10,
      text = "+%d%% chance of an extra cooking result - not counted in farm values" },
    { key = "dedicatedStudy", name = "Dedicated Study", max = 1, per = 1,
      text = "Daily (23h): +1 skill to your lowest profession, or 2-4 Elemental Essences when all are 300" },
}
L.MAX_LAYERS = 4
L.DEDICATED_STUDY_SPELL = 1225469
L.ESSENCES = { 7076, 7078, 7080, 7082 } -- Earth, Fire, Water, Air

local function settings() return ns.db.settings end
function L.Rank(key) return (settings().legacy or {})[key] or 0 end
function L.SetRank(key, rank)
    for _, p in ipairs(L.PERKS) do
        if p.key == key then
            settings().legacy[key] = math.max(0, math.min(p.max, math.floor(tonumber(rank) or 0)))
            ns.Prices.InvalidateCache(); ns.Refresh()
            return true
        end
    end
    return false
end
function L.Layers() return math.max(1, math.min(L.MAX_LAYERS, settings().layers or 1)) end
function L.SetLayers(n) settings().layers = math.max(1, math.min(L.MAX_LAYERS, math.floor(tonumber(n) or 1))); ns.Refresh() end

-- Fishing skill including temporary bonuses (a lure shows up as the modifier). nil = no Fishing.
function L.FishingSkill()
    local fishing = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(7620)) or (GetSpellInfo and GetSpellInfo(7620)) or "Fishing"
    local lines = ns.SkillLines()
    local line = lines[fishing] or lines.Fishing
    if line then return line[1] + line[2], line[1], line[2] end
    local r = ns.ProfessionSkill(fishing) or ns.ProfessionSkill("Fishing")
    return r, r, 0
end

-- Classic catch chance: skill (incl. lure) - zone skill + 5, in %; nothing below the zone skill.
function L.CatchChance(f, skill)
    if not (f.req and f.req.fishing) then return nil end
    skill = skill or L.FishingSkill()
    if not skill then return nil end
    if skill < f.req.fishing then return 0 end
    return math.max(0, math.min(1, (skill - f.req.fishing + 5) / 100))
end

-- Multipliers for a farm's predicted values: scale applies to everything, itemMult(id) per item.
function L.Modifiers(f)
    -- Layers are NOT counted: other players farm the other layers too, so hopping isn't free extra spawns.
    local scale = 1
    local catchMult = 1
    if f.type == "fish" then
        local c = L.CatchChance(f)
        if c then catchMult = c end
        catchMult = catchMult * (1 + L.Rank("luremaster") * 0.25) -- you always fish with a lure
    end
    scale = scale * catchMult
    local bh = 1 + L.Rank("bountifulHarvest") * 0.20
    local gathers = f.type == "herb" or f.type == "ore" or f.skinning
    local scarce = ns.FARM_SCARCE or {}
    return scale, function(id) return (gathers and scarce[id]) and bh or 1 end
end

-- Dedicated Study: expected value of one use at max professions (3 random Elemental Essences).
function L.DedicatedStudyValue()
    local sum = 0
    for _, id in ipairs(L.ESSENCES) do sum = sum + ns.Prices.Value(id) end
    return math.floor(3 * sum / #L.ESSENCES)
end

-- Is Dedicated Study known and off cooldown? nil when unknown.
function L.DedicatedStudyReady()
    local id = L.DEDICATED_STUDY_SPELL
    local known = (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id))
    if not known then return nil end
    local start, dur
    if C_Spell and C_Spell.GetSpellCooldown then
        local info = C_Spell.GetSpellCooldown(id)
        if info then start, dur = info.startTime, info.duration end
    elseif GetSpellCooldown then
        start, dur = GetSpellCooldown(id)
    end
    return (start or 0) == 0 or (dur or 0) <= 1.5
end

function L.LoginReminder()
    local ok, ready = pcall(L.DedicatedStudyReady)
    if ok and ready then
        ns.Print("Dedicated Study is ready (2-4 Elemental Essences at max professions, about " .. ns.ShortCoins(L.DedicatedStudyValue()) .. ").")
    end
end

-- Requirement lines for a farm, with your own skill where we can read it.
function L.RequirementLines(f)
    local out, r = {}, f.req or {}
    local function you(skill, need) if not skill then return " |cffff4040(you don't have it)|r" end
        return ((need and skill < need) and " |cffff4040" or " |cff40ff40") .. "(you: " .. skill .. ")|r" end
    if r.fishing then
        local total, rank, mod = L.FishingSkill()
        local line = string.format("Fishing %d, %d with lure for no misses", r.fishing, r.fishingClean or r.fishing + 95)
        if total then
            local c = L.CatchChance(f, total)
            line = string.format("Fishing %d, %d with lure for no misses %s(you: %d%s = %d%% land)|r", r.fishing, r.fishingClean or r.fishing + 95,
                (c or 0) >= 1 and "|cff40ff40" or ((c or 0) > 0 and "|cffffd100" or "|cffff4040"), rank, (mod or 0) > 0 and ("+" .. mod) or "", math.floor((c or 0) * 100 + 0.5))
        else
            line = line .. you(nil)
        end
        out[#out + 1] = line
    end
    if r.herbalism then out[#out + 1] = "Herbalism " .. r.herbalism .. (r.mainNodes and r.mainNodes > r.herbalism and ("-" .. r.mainNodes) or "") .. you(ns.ProfessionSkill("Herbalism"), r.herbalism) end
    if r.mining then out[#out + 1] = "Mining " .. r.mining .. (r.mainNodes and r.mainNodes > r.mining and ("-" .. r.mainNodes) or "") .. you(ns.ProfessionSkill("Mining"), r.mining) end
    if r.skinning then out[#out + 1] = "Skinning " .. r.skinning .. " (optional)" .. you(ns.ProfessionSkill("Skinning"), r.skinning) end
    for _, s in ipairs(f.requires or {}) do out[#out + 1] = s end
    return out
end

-- One line explaining which modifiers are in the prediction.
function L.ModifierNote(f)
    local parts = {}
    if f.type == "fish" and L.Rank("luremaster") > 0 then
        parts[#parts + 1] = "Luremaster " .. L.Rank("luremaster") .. " +" .. L.Rank("luremaster") * 25 .. "% catches"
    end
    if (f.type == "herb" or f.type == "ore" or f.skinning) and L.Rank("bountifulHarvest") > 0 then
        parts[#parts + 1] = "Bountiful Harvest " .. L.Rank("bountifulHarvest") .. " +" .. L.Rank("bountifulHarvest") * 20 .. "% scarce materials"
    end
    -- Layers are never counted (other players farm the other layers too); the card shows a "spawn-limited" tag.
    return #parts > 0 and ("Includes " .. table.concat(parts, ", ")) or nil
end
L.PerkNote = L.ModifierNote
