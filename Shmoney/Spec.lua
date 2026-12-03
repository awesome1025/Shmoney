-- Shmoney: class, talent spec and level, recorded with each session so results can be
-- compared between specs (a frost mage AoE-farms very differently from a holy paladin).
local _, ns = ...
local S = {}
ns.Spec = S

-- GetTalentTabInfo returns (name, icon, points, ...) on classic-era clients and
-- (id, name, description, icon, points, ...) on newer ones. Handle both.
local function tabInfo(i)
    local a, b, c, d, e = GetTalentTabInfo(i)
    if type(a) == "number" and type(b) == "string" then return b, tonumber(e) or 0 end
    return a, tonumber(c) or 0
end

function S.Current()
    local _, classToken = UnitClass("player")
    local out = { class = classToken or "UNKNOWN", level = UnitLevel("player") or 0, spec = "none", points = "" }
    if not (GetNumTalentTabs and GetTalentTabInfo) then return out end
    local ok, n = pcall(GetNumTalentTabs)
    if not ok or not n or n == 0 then return out end
    local best, bestPts, pts = nil, -1, {}
    for i = 1, n do
        local okI, name, p = pcall(tabInfo, i)
        if okI and name then
            pts[#pts + 1] = tostring(p)
            if p > bestPts then best, bestPts = name, p end
        end
    end
    out.points = table.concat(pts, "/")
    if best and bestPts > 0 then out.spec = best end
    return out
end

function S.Label(rec)
    if not rec then return "?" end
    local cls = rec.class and (rec.class:sub(1, 1) .. rec.class:sub(2):lower()) or "?"
    return (rec.spec and rec.spec ~= "none" and (rec.spec .. " ") or "") .. cls .. (rec.points ~= "" and (" (" .. rec.points .. ")") or "")
end
