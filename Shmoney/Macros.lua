-- Shmoney: a per-character targeting macro for the selected farm. It targets the farm's mobs
-- in value order, skipping dead ones and keeping a live target you already have.
-- Creating/editing macros is blocked in combat, so this only runs out of combat.
local _, ns = ...
local M = {}
ns.Macros = M

M.NAME = "SHM Target"
local MAX = 255

-- Pure: macro text for a list of mob names (tested).
function M.Body(mobs)
    local lines = { "/cleartarget [dead][help]" }
    local len = #lines[1]
    for _, name in ipairs(mobs or {}) do
        local line = "/targetexact [noexists] " .. name
        if len + 1 + #line > MAX then break end
        lines[#lines + 1] = line
        len = len + 1 + #line
    end
    return table.concat(lines, "\n"), #lines - 1
end

function M.Create(farm)
    if not farm or farm.type ~= "mob" and farm.type ~= "dungeon" then
        ns.Print("targeting macros are for mob farms.")
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        ns.Print("can't create macros in combat - try again after the fight.")
        return false
    end
    local mobs = farm.mobs or {}
    if farm.type == "dungeon" then ns.Print("dungeon farms have no fixed mob list - the macro is for open-world farms."); return false end
    local body, n = M.Body(mobs)
    local idx = GetMacroIndexByName(M.NAME)
    local icon = "INV_Misc_QuestionMark"
    if idx and idx > 0 then
        EditMacro(idx, M.NAME, icon, body)
    else
        local okCreate, res = pcall(CreateMacro, M.NAME, icon, body, true)
        if not okCreate or not res then
            ns.Print("couldn't create the macro (your character macro slots may be full).")
            return false
        end
        idx = res
    end
    if PickupMacro and not (CursorHasItem and CursorHasItem()) then PickupMacro(idx) end
    ns.Print(string.format("'%s' now targets %d mob type(s) for %s. It's on your cursor - drop it on an action bar.", M.NAME, n, farm.name))
    return true
end
