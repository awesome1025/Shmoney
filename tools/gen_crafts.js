// Generates Shmoney/Data_Crafts.lua: every item-making recipe (Alchemy, Blacksmithing, Engineering, Leatherworking,
// Tailoring, Cooking, First Aid, Smelting, Enchanting rods/oils) with reagents, skill needed and where it's learned.
// The addon prices everything live (TSM / Auctionator / vendor) so you can find cheap flips and vendor flips.
// Usage: node tools/gen_crafts.js
"use strict";
const fs = require("fs");
const path = require("path");
const { load } = require("./farmgen/model.js");

const ROOT = path.resolve(__dirname, "..");
const M = load({});
const q = M.q;
const PROFS = { 171: "Alchemy", 164: "Blacksmithing", 202: "Engineering", 165: "Leatherworking", 197: "Tailoring",
  185: "Cooking", 129: "First Aid", 186: "Smelting", 333: "Enchanting" };

// latest spell row per id (patch builds <= 1.12)
const spells = {};
for (const s of q("select * from spell_template where build <= 5875 order by build")) spells[s.entry] = s;
// teaching spell (effect 36) -> crafted spell
const taughtBy = {};
for (const s of Object.values(spells)) for (let e = 1; e <= 3; e++) if (s["effect" + e] === 36 && s["effectTriggerSpell" + e]) taughtBy[s["effectTriggerSpell" + e]] = s.entry;
const trainerReq = {}; for (const r of q("select spell, min(reqskillvalue) v from npc_trainer group by spell")) trainerReq[r.spell] = r.v;
for (const r of q("select spell, min(reqskillvalue) v from npc_trainer_template group by spell")) if (trainerReq[r.spell] == null) trainerReq[r.spell] = r.v;
const recipeItem = {}; for (const r of q("select entry, required_skill_rank, spellid_1 from item_template where class = 9 and spellid_1 > 0 order by patch")) recipeItem[r.spellid_1] = r;
// vendor-sold items (unlimited stock): unit buy price
const vendorBuy = {};
const buyRow = {}; for (const r of q("select entry, buy_price, buy_count from item_template where patch <= 10 order by patch")) buyRow[r.entry] = r;
for (const r of q("select distinct v.item from npc_vendor v where v.maxcount = 0 union select distinct t.item from npc_vendor_template t where t.maxcount = 0")) {
  const it = buyRow[r.item]; if (it && it.buy_price > 0) vendorBuy[r.item] = Math.max(1, Math.round(it.buy_price / Math.max(1, it.buy_count || 1)));
}

const crafts = [], seen = new Set(), names = {}, sell = {};
for (const a of q("select skill_id, spell_id, min(min_value) minv from skill_line_ability where skill_id in (" + Object.keys(PROFS).join(",") + ") group by skill_id, spell_id")) {
  const s = spells[a.spell_id]; if (!s || s.effect1 !== 24 || !s.effectItemType1) continue;
  const out = M.items[s.effectItemType1]; if (!out) continue;
  if (seen.has(s.entry)) continue; seen.add(s.entry);
  const mats = [];
  for (let i = 1; i <= 8; i++) if (s["reagent" + i] > 0 && s["reagentCount" + i] > 0) mats.push([s["reagent" + i], s["reagentCount" + i]]);
  if (!mats.length || mats.some(([id]) => !M.items[id])) continue;
  const teach = taughtBy[s.entry];
  const rec = teach && recipeItem[teach];
  const req = (teach && trainerReq[teach]) ?? (rec && rec.required_skill_rank) ?? trainerReq[s.entry] ?? a.minv ?? 1;
  const count = (s.effectBasePoints1 + 1 + s.effectBasePoints1 + Math.max(1, s.effectBaseDice1)) / 2;
  const cdMs = Math.max(s.recoveryTime || 0, s.categoryRecoveryTime || 0);
  crafts.push({ s: s.entry, p: PROFS[a.skill_id], r: req, i: out.entry, c: Math.round(count * 10) / 10, m: mats,
    sn: s.name !== out.name ? s.name : undefined, cd: cdMs >= 3600000 ? Math.round(cdMs / 3600000) : undefined,
    rec: rec ? rec.entry : undefined, sd: M.soldPerDay(out.entry) != null ? Math.round(M.soldPerDay(out.entry) * 10) / 10 : undefined });
  for (const id of [out.entry, ...mats.map(m => m[0])]) { names[id] = M.items[id].name; sell[id] = M.items[id].sell_price; }
  if (rec) names[rec.entry] = M.items[rec.entry] && M.items[rec.entry].name;
}
// ---- WoW Forever changes to cooldown crafts (client 1.60.1; Wowhead Forever notes via kami-labs.fr,
// warcraftmaps.com and timesaver.gg, Nov-Dec 2026; Salt Shaker 3 days + 2 hides per salt confirmed by a player).
// Forever shortened the long cooldowns by an hour and made Iron to Gold / Mithril to Truesilver hourly on their
// own timers. Every other transmute shares one "Transmute" timer: casting Arcanite locks them all for 47 h.
const FOREVER_CD = { 11479: 1, 11480: 1, 17187: 47, 18560: 95, 22430: 2, 25146: 0.17, // Elemental Fire: 10 min
  17559: 23, 17560: 23, 17561: 23, 17562: 23, 17563: 23, 17564: 23, 17565: 23, 17566: 23 };
const SHARED_TRANSMUTE = new Set([17187, 22430, 25146, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566]);
for (const c of crafts) {
  if (FOREVER_CD[c.s]) c.cd = FOREVER_CD[c.s];
  if (SHARED_TRANSMUTE.has(c.s)) c.sh = "transmute";
  if (c.s === 18560) c.r = 230;   // Mooncloth: Tailoring 230 on Forever (250 in classic)
  if (c.s === 19047) c.c = 2;     // Cured Rugged Hide: 2 per Refined Deeprock Salt on Forever
}
// The Salt Shaker is an item you use (Leatherworking 250), not a recipe, so it isn't in the skill data.
{
  const salt = 8150, refined = 15409, shaker = 15846;
  if (M.items[salt] && M.items[refined] && M.items[shaker]) {
    crafts.push({ s: 19566, p: "Leatherworking", r: 250, i: refined, c: 1, m: [[salt, 1]], sn: "Salt Shaker", cd: 71, rec: shaker,
      sd: M.soldPerDay(refined) != null ? Math.round(M.soldPerDay(refined) * 10) / 10 : undefined });
    for (const id of [salt, refined, shaker]) { names[id] = M.items[id].name; sell[id] = M.items[id].sell_price; }
  }
}
crafts.sort((a, b) => a.p.localeCompare(b.p) || a.r - b.r);

// ---- where things come from: recipe sources (vendor / drop / quest) and vendors for reagents, with map spots
const inPatch = "patch_min <= 10 and patch_max >= 10";
const mapName = {}; for (const r of q("select entry, map_name from map_template")) mapName[r.entry] = r.map_name;
const FT = {}; for (const r of q("select id, our_mask, friendly_mask from faction_template order by build")) FT[r.id] = r;
const side = t => { const f = FT[t.faction]; const m = f ? (f.our_mask | f.friendly_mask) : 0; return m & 2 ? "A" : m & 4 ? "H" : "N"; };
const spawnOf = {}; for (const r of q(`select id, map, position_x x, position_y y from creature where ${inPatch} order by guid`)) if (!spawnOf[r.id]) spawnOf[r.id] = r;
function place(npcID) {
  const s = spawnOf[npcID]; if (!s) return null;
  const p = M.locate(s.map, s.x, s.y);
  return p ? { zone: p.zone, x: p.x, y: p.y, map: p.uiMapID } : { zone: mapName[s.map] || "?" };
}
// vendors (direct and via vendor templates)
const sellers = {}; // item -> [{npc, limited}]
const addSeller = (item, npc, maxcount) => (sellers[item] = sellers[item] || []).push({ npc, limited: maxcount > 0 });
for (const r of q("select entry, item, maxcount from npc_vendor")) addSeller(r.item, r.entry, r.maxcount);
const byTemplate = {}; for (const t of Object.values(M.tmpl)) if (t.vendor_id) (byTemplate[t.vendor_id] = byTemplate[t.vendor_id] || []).push(t.entry);
for (const r of q("select entry, item, maxcount from npc_vendor_template")) for (const npc of byTemplate[r.entry] || []) addSeller(r.item, npc, r.maxcount);
// up to `perSide` vendors each for Alliance, Horde and neutral, one per zone, so the addon can pick one near you
function vendorList(item, perSide) {
  const out = [], seen = new Set(), n = { A: 0, H: 0, N: 0 };
  for (const s of sellers[item] || []) {
    const t = M.tmpl[s.npc]; const p = t && place(s.npc); if (!p || !p.map) continue;
    const sd = side(t);
    if (n[sd] >= perSide || seen.has(p.zone + sd)) continue;
    seen.add(p.zone + sd); n[sd]++;
    out.push([t.name, p.zone, p.x, p.y, p.map, sd, s.limited ? 1 : 0]);
  }
  return out;
}
const recIDs = new Set(crafts.filter(c => c.rec).map(c => c.rec));
// drops: expected count per kill from the loot model (references included)
const droppers = {}; // rec -> [{name, chance, npc}]
for (const t of Object.values(M.tmpl)) {
  if (!t.loot_id) continue;
  const v = M.mob(t.entry, { allowElite: true }); if (!v) continue;
  for (const [id, c] of Object.entries(v.counts)) if (recIDs.has(+id) && c > 0) (droppers[id] = droppers[id] || []).push({ name: t.name, chance: c, npc: t.entry, lvl: t.level_max });
}
const questFor = {};
for (const r of q("select Title, RewItemId1, RewItemId2, RewItemId3, RewItemId4, RewChoiceItemId1, RewChoiceItemId2, RewChoiceItemId3, RewChoiceItemId4, RewChoiceItemId5, RewChoiceItemId6 from quest_template")) {
  for (const k of Object.keys(r)) if (k !== "Title" && recIDs.has(r[k]) && !questFor[r[k]]) questFor[r[k]] = r.Title;
}
const sources = {};
for (const id of recIDs) {
  const src = {};
  const v = vendorList(id, 2); if (v.length) src.v = v;
  const d = droppers[id] || [];
  const names = new Set(d.map(x => x.name));
  if (names.size > 20) { const lv = d.map(x => x.lvl).sort((a, b) => a - b); src.w = [lv[0], lv[lv.length - 1]]; }
  else if (d.length) {
    const best = {}; for (const x of d) if (!best[x.name] || x.chance > best[x.name].chance) best[x.name] = x;
    src.d = Object.values(best).sort((a, b) => b.chance - a.chance).slice(0, 3).map(x => {
      const p = place(x.npc) || {}; return [x.name, Math.round(x.chance * 1000) / 10, p.zone || "?", p.x, p.y, p.map];
    });
  }
  if (questFor[id]) src.q = questFor[id];
  if (Object.keys(src).length) sources[id] = src;
}
const matVendors = {};
for (const c of crafts) for (const [id] of c.m) if (vendorBuy[id] && !matVendors[id]) { const v = vendorList(id, 3); if (v.length) matVendors[id] = v; }

const lua = v => {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "number") return String(v);
  if (typeof v === "string") return '"' + v.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';
  if (Array.isArray(v)) return "{" + v.map(lua).join(",") + "}";
  return "{" + Object.entries(v).filter(([, x]) => x !== undefined).map(([k, x]) => (/^[a-z_]\w*$/i.test(k) ? k : "[" + k + "]") + "=" + lua(x)).join(",") + "}";
};
const usedVendor = {}; for (const c of crafts) for (const [id] of c.m) if (vendorBuy[id]) usedVendor[id] = vendorBuy[id];
const body = `-- Shmoney recipe list. GENERATED by tools/gen_crafts.js on ${new Date().toISOString()} - do not edit.
-- Source: vMaNGOS classic world DB. s=spell, p=profession, r=skill needed to learn, i=item made, c=avg count,
-- m={{reagent,count}}, sn=spell name when it differs, cd=cooldown hours (WoW Forever values), sh="transmute" = shares the alchemy transmute timer, rec=recipe item or tool (not from a trainer), sd=region sold/day at generation (TSM).
local _, ns = ...
ns.CRAFTS = {
${crafts.map(c => "  " + lua(c)).join(",\n")}
}
-- reagents sold by vendors (unlimited stock): unit buy price in copper, before Bartering
ns.CRAFT_VENDOR = ${lua(usedVendor)}
ns.CRAFT_NAMES = ${lua(names)}
-- where recipes come from: v = vendors {name, zone, x, y, uiMap, side A/H/N, limited stock}, d = drops {mob, % per kill,
-- zone, x, y, uiMap}, w = world drop {mob level min, max}, q = quest reward
ns.CRAFT_SOURCES = ${lua(sources)}
-- vendors that sell each reagent: {name, zone, x, y, uiMap, side A/H/N, limited stock}
ns.CRAFT_MAT_VENDORS = ${lua(matVendors)}
-- vendor sell prices, used until the client has the item cached
ns.ITEM_SELL = ns.ITEM_SELL or {}
for id, v in pairs(${lua(sell)}) do ns.ITEM_SELL[id] = v end
`;
fs.writeFileSync(path.join(ROOT, "Shmoney", "Data_Crafts.lua"), body);
const by = {}; for (const c of crafts) by[c.p] = (by[c.p] || 0) + 1;
console.log("wrote Shmoney/Data_Crafts.lua:", crafts.length, "recipes", JSON.stringify(by), (body.length / 1024).toFixed(0) + " KB");
