// Farm model: classic baseline (vMaNGOS world DB, GPL-2.0) + drop rates players confirmed on Forever
// (data/overrides.json, Shmoney session codes -> data/measured.json) + zone maps from the Forever client
// (wago.tools CSV, see zones.js) + prices (TSM AppHelper sale data, Auctionator scan).
// Everything is per-hour for a level-60 working at a deliberately slow pace.
"use strict";
const fs = require("fs");
const path = require("path");
const { DatabaseSync } = require("node:sqlite");

const ROOT = path.resolve(__dirname, "..", "..");
const WOW = process.env.WOW_PATH || "E:/World of Warcraft/_forever_";
// Your WoW account folder: $WOW_ACCOUNT, else the first account folder that has this SavedVariables file.
function account(file) {
  if (process.env.WOW_ACCOUNT) return process.env.WOW_ACCOUNT;
  try {
    for (const a of fs.readdirSync(`${WOW}/WTF/Account`)) if (fs.existsSync(`${WOW}/WTF/Account/${a}/SavedVariables/${file}`)) return a;
  } catch (e) { /* no WoW install here */ }
  return "UNKNOWN";
}
const P = {
  db: path.join(ROOT, "data", "vmangos", "mangos.sqlite"),
  auctionator: `${WOW}/WTF/Account/${account("Auctionator.lua")}/SavedVariables/Auctionator.lua`,
  tsm: `${WOW}/Interface/AddOns/TradeSkillMaster_AppHelper/AppData.lua`,
  measured: path.join(ROOT, "data", "measured.json"),
  overrides: path.join(ROOT, "data", "overrides.json"),
};
const PATCH = 10;
const AH_CUT = 0.95;
const inPatch = "patch_min <= 10 and patch_max >= 10";

function load(opts = {}) {
  const db = new DatabaseSync(P.db, { readOnly: true });
  const q = (s, ...a) => db.prepare(s).all(...a);
  const M = { q, opts };

  // ---------------------------------------------------------------- prices
  const items = {};
  for (const r of q("select entry, name, quality, sell_price, class, subclass, inventory_type, bonding, patch from item_template order by patch"))
    if (r.patch <= PATCH) items[r.entry] = r;
  M.items = items;
  let A = {};
  try {
    const decode = require(path.join(ROOT, "tools", "auctionator_decode.js"));
    A = decode.read(P.auctionator)["PvP Alliance"] || {};
  } catch (e) { console.error("auctionator: " + e.message); }
  let SALE = {};
  try {
    const tsm = require(path.join(ROOT, "tools", "tsm_decode.js")).read(P.tsm);
    SALE = (tsm["AUCTIONDB_REGION_SALE|Forever-US"] || { items: {} }).items;
  } catch (e) { console.error("tsm: " + e.message); }
  const T = Math.floor((Date.now() / 1000 - 1577836800) / 86400);
  const med = v => { const s = [...v].sort((a, b) => a - b); return s.length ? s[s.length >> 1] : null; };
  const priceCache = {};
  M.isGear = id => { const it = items[id]; return !!it && (it.class === 2 || it.class === 4) && it.inventory_type > 0; };
  M.price = function (id) {
    if (id in priceCache) return priceCache[id];
    const it = items[id]; let p = 0, src = "none";
    if (it) {
      p = it.sell_price; src = "vendor";
      const e = A[id];
      if (it.quality > 0 && !M.isGear(id) && it.bonding !== 1) {
        const ts = SALE[id];
        const lows = e ? Object.keys(e.h || {}).map(Number).filter(d => d >= T - 5).map(d => (e.l && e.l[d]) || e.h[d]).filter(x => x > 0) : [];
        const days = e ? Object.keys(e.a || {}).map(Number).sort((a, b) => a - b) : [];
        const listed = days.length ? e.a[days[days.length - 1]] : 0;
        let ah = null;
        if (ts && ts[1] >= 1000) ah = Math.min(ts[0], e && e.m ? Math.min(e.m, med(lows) || e.m) : ts[0]);
        else if (!ts && e && e.m && listed >= 5) ah = Math.min(e.m, med(lows) || e.m);
        if (ah == null && it.seenAH && !ts && !e) ah = it.seenAH; // a new item: the AH price players saw in game
        if (ah != null && ah * AH_CUT > p) { p = ah * AH_CUT; src = "AH"; }
      }
    }
    return (priceCache[id] = { p, src });
  };
  // Items the database doesn't have (new raid loot), as Shmoney sessions saw them in game:
  // { [id]: { n: name, q: quality, s: vendor price, c: class, b: binding, ah: AH price } }
  M.addSeen = function (seen) {
    for (const [id, x] of Object.entries(seen || {})) {
      if (items[id] || !x || !x.n) continue;
      items[id] = { entry: +id, name: x.n, quality: x.q == null ? 1 : x.q, sell_price: x.s || 0, class: x.c,
        inventory_type: (x.c === 2 || x.c === 4) ? 1 : 0, bonding: x.b || 0, seenAH: x.ah || null, seen: true };
      delete priceCache[id];
    }
  };
  M.soldPerDay = id => (SALE[id] ? SALE[id][1] / 1000 : null);

  // ---------------------------------------------------------------- loot expected counts
  const loadLoot = t => { const m = {}; for (const r of q(`select * from ${t} where ${inPatch}`)) (m[r.entry] = m[r.entry] || []).push(r); return m; };
  const LOOT = loadLoot("creature_loot_template"), REF = loadLoot("reference_loot_template"),
    SKIN = loadLoot("skinning_loot_template"), GO_LOOT = loadLoot("gameobject_loot_template"), FISH = loadLoot("fishing_loot_template");
  function ev(rows, depth = 0, out = {}) {
    if (!rows || depth > 4) return out;
    const groups = {};
    for (const r of rows) {
      if (r.ChanceOrQuestChance < 0 || r.condition_id) continue;
      if (r.groupid === 0) add(r, r.ChanceOrQuestChance / 100);
      else (groups[r.groupid] = groups[r.groupid] || []).push(r);
    }
    for (const g of Object.values(groups)) {
      const expl = g.filter(r => r.ChanceOrQuestChance > 0), eq = g.filter(r => r.ChanceOrQuestChance === 0);
      const used = expl.reduce((s, r) => s + r.ChanceOrQuestChance, 0);
      for (const r of expl) add(r, r.ChanceOrQuestChance / 100);
      for (const r of eq) add(r, Math.max(0, 100 - used) / 100 / eq.length);
    }
    return out;
    function add(r, p) {
      if (p <= 0) return;
      if (r.mincountOrRef < 0) {
        const sub = ev(REF[-r.mincountOrRef], depth + 1, {}); const k = p * Math.max(1, r.maxcount);
        for (const [id, c] of Object.entries(sub)) out[id] = (out[id] || 0) + c * k; return;
      }
      out[r.item] = (out[r.item] || 0) + p * (r.mincountOrRef + r.maxcount) / 2;
    }
  }
  M.ev = ev;

  const FOREVER_FISH = [];
  // Player-confirmed chances win over everything.
  let OVERRIDE = {};
  try { OVERRIDE = JSON.parse(fs.readFileSync(P.overrides, "utf8")); } catch (e) { /* none */ }
  M.OVERRIDE = OVERRIDE;

  // Split expected counts into value per event: steady (>=2% and not a recipe) vs rare.
  M.valueOf = function (counts) {
    const out = { steady: 0, rare: 0, ah: 0, vendor: 0, items: {} };
    for (const [id, c] of Object.entries(counts)) {
      const pr = M.price(id); const v = c * pr.p; if (!v) continue;
      const rare = c < 0.02 || (items[id] && items[id].class === 9);
      if (rare) out.rare += v; else { out.steady += v; if (pr.src === "AH") out.ah += v; else out.vendor += v; }
      out.items[id] = { count: c, value: v, rare, src: pr.src };
    }
    return out;
  };

  // ---------------------------------------------------------------- creatures
  const tmpl = {};
  for (const r of q("select * from creature_template order by patch")) if (r.patch <= PATCH) tmpl[r.entry] = r;
  M.tmpl = tmpl;
  const FT = {}; for (const r of q("select id, our_mask, friendly_mask from faction_template order by build")) FT[r.id] = r;
  const aligned = f => { const r = FT[f]; return r ? ((r.our_mask | r.friendly_mask) & 6) !== 0 : false; };
  const mobCache = {};
  M.mob = function (id, { allowElite = false } = {}) {
    const key = id + (allowElite ? "e" : "");
    if (key in mobCache) return mobCache[key];
    const t = tmpl[id];
    if (!t || t.npc_flags !== 0 || t.type === 8 || aligned(t.faction) || (!allowElite && t.rank !== 0)) return (mobCache[key] = null);
    const drops = ev(LOOT[t.loot_id]);
    const ov = OVERRIDE[t.name];
    if (ov) for (const [it, c] of Object.entries(ov)) if (/^[0-9]+$/.test(it)) drops[it] = c;
    const skins = t.skinning_loot_id ? ev(SKIN[t.skinning_loot_id]) : {};
    const loot = M.valueOf(drops), skin = M.valueOf(skins);
    const coin = (t.gold_min + t.gold_max) / 2;
    const steady = coin + loot.steady + skin.steady + skin.rare;
    if (steady + loot.rare <= 0) return (mobCache[key] = null);
    const counts = {}; // expected units per kill (loot + skins) for live repricing in game
    for (const [k, c] of Object.entries(drops)) counts[k] = (counts[k] || 0) + c;
    for (const [k, c] of Object.entries(skins)) counts[k] = (counts[k] || 0) + c;
    return (mobCache[key] = { id, name: t.name, lvlMin: t.level_min, lvlMax: t.level_max, rank: t.rank, coin, loot, skin,
      skinnable: !!t.skinning_loot_id, total: steady, rare: loot.rare, counts, forever: !!ov });
  };

  // pools: each pooled spawn counts max_limit / members
  const poolScale = (poolTable, guidCol) => {
    const of = {}, members = {}, limit = {};
    for (const r of q(`select ${guidCol} guid, pool_entry from ${poolTable} where ${inPatch}`)) { of[r.guid] = r.pool_entry; members[r.pool_entry] = (members[r.pool_entry] || 0) + 1; }
    for (const r of q(`select entry, max_limit from pool_template where ${inPatch}`)) limit[r.entry] = r.max_limit;
    return guid => { const pe = of[guid]; return pe && limit[pe] > 0 ? Math.min(1, limit[pe] / members[pe]) : 1; };
  };
  M.creaturePool = poolScale("pool_creature", "guid");
  M.goPool = poolScale("pool_gameobject", "guid");

  // ---------------------------------------------------------------- zones (map % from world coords)
  const ZONES = require("./zones.js").load();
  M.locate = ZONES.locate;
  M.uiMapID = ZONES.uiMapID;
  M.zones = Object.fromEntries(Object.keys(ZONES.uiMapID).map(z => [z, true]));

  M.fishLoot = FISH; M.goLoot = GO_LOOT; M.foreverFish = FOREVER_FISH;
  try { M.measured = JSON.parse(fs.readFileSync(P.measured, "utf8")); } catch (e) { M.measured = {}; }
  for (const m of Object.values(M.measured)) M.addSeen(m.seen);
  return M;
}

module.exports = { load, P, AH_CUT, account };
