// Generates Shmoney/Data_Farms.lua: the farm list the addon shows.
// Usage: node tools/gen_farms.js            (needs data/vmangos/mangos.sqlite, see tools/fetch_vmangos.js)
// Env:   NOFOREVER=1  ignore Forever-measured drop rates;  TOP_MOBS=120
"use strict";
const fs = require("fs");
const path = require("path");
const { load } = require("./farmgen/model.js");

const ROOT = path.resolve(__dirname, "..");
const M = load({ noForever: !!process.env.NOFOREVER });
const q = M.q;
// Openable containers (junkboxes, Mithril Bound Trunks): worth the larger of their price and their expected
// contents (items + coin). CONTENTS is written out so the addon's predictions use it too; tracking counts the
// contents when you open the box, so the box itself stays at its own price in sessions.
const CONTENTS = {};
const BOXES = {}; // box id -> { c: coin per box, i: [[itemID, expected per box], ...] } (what's inside, for the loot tab)
{
  const money = {}; for (const r of q("select entry, min_money_loot a, max_money_loot b from item_template where max_money_loot > 0")) money[r.entry] = (r.a + r.b) / 2;
  const basePrice = M.price;
  M.price = id => {
    const pr = basePrice(id);
    if (!pr._c) {
      pr._c = true;
      const rows = q(`select * from item_loot_template where entry = ? and ${inPatch}`, id);
      if (rows.length || money[id]) {
        const ev = rows.length ? M.ev(rows) : {};
        const v = Object.entries(ev).reduce((t, [it, c]) => t + c * M.price(it).p, 0) + (money[id] || 0);
        if (v > pr.p) {
          pr.p = v; pr.src = "contents"; CONTENTS[id] = Math.round(v);
          const inside = Object.entries(ev).map(([it, c]) => ({ it: +it, c, v: c * M.price(it).p })).filter(x => x.v > 0)
            .sort((a, b) => b.v - a.v).slice(0, 12);
          BOXES[id] = { c: Math.round(money[id] || 0), i: inside.map(x => [x.it, Math.round(x.c * 1000) / 1000]) };
        }
      }
    }
    return pr;
  };
}
const inPatch = "patch_min <= 10 and patch_max >= 10";
const slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
const r1 = x => Math.round(x * 10) / 10;

// Top items by value per hour -> [{id, perHour, rare}], plus the value of everything else (static, vendor-ish).
function itemList(counts, perEvent, keep = 8) {
  const rows = [];
  for (const [id, c] of Object.entries(counts)) {
    const pr = M.price(id); const v = c * perEvent * pr.p; if (v <= 0) continue;
    const rare = c < 0.02 || (M.items[id] && M.items[id].class === 9);
    rows.push({ id: +id, perHour: c * perEvent, value: v, rare, src: pr.src });
  }
  rows.sort((a, b) => b.value - a.value);
  const steady = rows.filter(r => !r.rare), rare = rows.filter(r => r.rare);
  const kept = steady.slice(0, keep).concat(rare.slice(0, 3));
  const other = steady.slice(keep).reduce((s, r) => s + r.value, 0);
  const rareOther = rare.slice(3).reduce((s, r) => s + r.value, 0);
  return { kept, other, rareOther };
}

// ---------------------------------------------------------------------------------- layering
// WoW Forever has layers: each has its own spawns, so hopping layers raises any spawn-limited rate.
// layers = value multiplier for 1..4 layers (relative to 1), with ~5% of time lost per extra layer to hopping.
// Only spawn-limited farms gain; a farm already limited by your kill or travel speed stays at 1.
const MAX_LAYERS = 4, HOP_COST = 0.05;
const layerScale = rateFor => { const base = rateFor(1); if (!(base > 0)) return undefined;
  const out = [1]; for (let L = 2; L <= MAX_LAYERS; L++) out.push(r1x(Math.max(1, rateFor(L) / base * (1 - HOP_COST * (L - 1)))));
  return out.every(x => x === 1) ? undefined : out; };
const r1x = x => Math.round(x * 100) / 100;

// Skinning skill needed for a mob level (classic formula).
const skinReq = lvl => Math.min(300, lvl <= 10 ? 1 : lvl <= 20 ? (lvl - 10) * 10 : lvl * 5);

// Fishing: zone skill per area (falls back to the parent zone). Catch chance = skill (incl. lure) - zone + 5, so
// you need the zone skill to catch anything and zone + 95 for no getaways.
const FISH_SKILL = {}; for (const r of q("select entry, skill from skill_fishing_base_level")) FISH_SKILL[r.entry] = r.skill;
const AREA = {}; for (const r of q("select entry, zone_id, name from area_template")) AREA[r.entry] = r;
const AREA_BY_NAME = {}; for (const r of Object.values(AREA)) if (!r.zone_id) AREA_BY_NAME[r.name] = r.entry;
const fishSkill = entry => FISH_SKILL[entry] ?? (AREA[entry] && FISH_SKILL[AREA[entry].zone_id]);

// ---------------------------------------------------------------------------------- mob grinds
function mobFarms() {
  const R = 100, TOP = +(process.env.TOP_MOBS || 120);
  const killSecs = v => (v.lvlMax >= 57 ? 36 : v.lvlMax >= 52 ? 30 : v.lvlMax >= 45 ? 24 : v.lvlMax >= 38 ? 20 : 17) + (v.skinnable ? 4 : 0);
  const spawns = [];
  for (const s of q(`select guid, id, id2, id3, id4, id5, map, position_x x, position_y y, spawntimesecsmin a, spawntimesecsmax b from creature where map in (0,1) and ${inPatch}`)) {
    const ids = [s.id, s.id2, s.id3, s.id4, s.id5].filter(Boolean);
    const f = M.creaturePool(s.guid);
    for (const id of ids) {
      const v = M.mob(id); if (!v || v.lvlMax < 10) continue;
      spawns.push({ map: s.map, x: s.x, y: s.y, v, rate: f / ids.length * 3600 / Math.max(60, (s.a + s.b) / 2) });
    }
  }
  const cells = {}; const ck = (m, x, y) => m + ":" + Math.floor(x / R) + ":" + Math.floor(y / R);
  for (const s of spawns) (cells[ck(s.map, s.x, s.y)] = cells[ck(s.map, s.x, s.y)] || []).push(s);
  const near = s => { const out = []; const cx = Math.floor(s.x / R), cy = Math.floor(s.y / R);
    for (let i = -1; i <= 1; i++) for (let j = -1; j <= 1; j++) for (const o of cells[s.map + ":" + (cx + i) + ":" + (cy + j)] || []) if (Math.hypot(o.x - s.x, o.y - s.y) <= R) out.push(o); return out; };
  const res = [];
  for (const c of spawns) {
    const nb = near(c).sort((a, b) => b.v.total / killSecs(b.v) - a.v.total / killSecs(a.v));
    let budget = 3600, kills = 0, val = 0; const sel = [];
    for (const s of nb) { const t = killSecs(s.v); const k = Math.min(s.rate, budget / t); if (k <= 0) break; budget -= k * t; kills += k; val += k * s.v.total; sel.push([s, k]); }
    res.push({ c, kills, gph: val, sel, n: nb.length, nb });
  }
  res.sort((a, b) => b.gph - a.gph);
  const picked = [], seen = new Set(), perBracket = {};
  for (const r of res) {
    const mix = {}; for (const [s, k] of r.sel) mix[s.v.name] = (mix[s.v.name] || 0) + k;
    const main = Object.entries(mix).sort((a, b) => b[1] - a[1])[0]; if (!main) continue;
    // zone by majority of the camp's own kills (a camp centre on a zone border can fall in the neighbour),
    // placed at the busiest spawn in that zone
    const votes = {}, best = {};
    for (const [s, k] of r.sel) {
      const l = M.locate(s.map, s.x, s.y); if (!l) continue;
      votes[l.zone] = (votes[l.zone] || 0) + k;
      if (!best[l.zone] || k > best[l.zone].k) best[l.zone] = { k, l };
    }
    const zone = Object.entries(votes).sort((a, b) => b[1] - a[1])[0]; if (!zone) continue;
    const centre = M.locate(r.c.map, r.c.x, r.c.y);
    const loc = centre && centre.zone === zone[0] ? centre : best[zone[0]].l;
    const key = loc.zone + "|" + main[0];
    if (seen.has(key) || picked.some(p => p.r.c.map === r.c.map && Math.hypot(p.r.c.x - r.c.x, p.r.c.y - r.c.y) < 300)) continue;
    const lvl = Math.max(...r.sel.map(([s]) => s.v.lvlMax)); const br = Math.floor(lvl / 10);
    const inTop = picked.length < TOP; const bracketNeed = (perBracket[br] || 0) < 8;
    if (!inTop && !bracketNeed) continue;
    seen.add(key); perBracket[br] = (perBracket[br] || 0) + 1;
    picked.push({ r, mix, loc });
  }
  return nameAndMerge(picked.map(({ r, mix, loc }) => {
    const counts = {}; let coin = 0, fv = 0; const lv = [];
    for (const [s, k] of r.sel) {
      coin += k * s.v.coin; if (s.v.forever) fv += k; lv.push(s.v.lvlMin, s.v.lvlMax);
      for (const [id, c] of Object.entries(s.v.counts)) counts[id] = (counts[id] || 0) + c * k;
    }
    const il = itemList(counts, 1);
    const mobs = Object.entries(mix).sort((a, b) => b[1] - a[1]).map(([n]) => n);
    const skin = r.sel.some(([s, k]) => s.v.skinnable && k > r.kills * 0.3);
    const name = mobs.slice(0, 2).join(" & ");
    const greedy = L => { let budget = 3600, val = 0; for (const s of r.nb) { const t = killSecs(s.v); const k = Math.min(s.rate * L, budget / t); if (k <= 0) break; budget -= k * t; val += k * s.v.total; } return val; };
    const lvMax = Math.max(...lv);
    return {
      id: "mob:" + slug(loc.zone) + ":" + slug(mobs[0]), type: "mob", name, zone: loc.zone, x: loc.x, y: loc.y,
      lvlMin: Math.min(...lv), lvlMax: Math.max(...lv), mobs: mobs.slice(0, 6), perHour: r1(r.kills), unit: "kills",
      coinPH: Math.round(coin), otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept,
      skinning: skin, forever: r.kills ? Math.round(100 * fv / r.kills) : 0, predGPH: Math.round(r.gph + 0),
      layers: layerScale(greedy), req: skin ? { skinning: skinReq(lvMax) } : undefined,
      _w: { map: r.c.map, x: r.c.x, y: r.c.y },
    };
  }));
}

// Name a mob farm after what pays: one item that's most of the gold ("Essence of Water"), two that are
// ("Vulture Gizzard & Basilisk Brain"), or a place when it's a mix ("Northwest Blasted Lands mix").
// Then merge camps that are the same farm: same zone, same main loot, within ~900 yards. The best camp keeps
// its id and numbers; the others become extra waypoints and their ids become aliases (old sessions still match).
const MERGE_YARDS = 900;
function direction(x, y) {
  const ns = y < 38 ? "North" : y > 62 ? "South" : "", ew = x < 38 ? "west" : x > 62 ? "east" : "";
  if (ns && ew) return ns + ew;
  if (ns) return ns;
  if (ew) return ew[0].toUpperCase() + ew.slice(1);
  return "Central";
}
function nameAndMerge(farms) {
  for (const f of farms) {
    const steady = f.items.filter(i => !i.rare).sort((a, b) => b.value - a.value);
    const total = f.coinPH + f.otherPH + steady.reduce((t, i) => t + i.value, 0);
    const share = i => (steady[i] ? steady[i].value / total : 0);
    const nm = i => M.items[steady[i].id].name;
    // one item only when it clearly carries the farm; two when together they're nearly all of it
    if (share(0) >= 0.55) f._key = [steady[0].id];
    else if (share(0) + share(1) >= 0.75 && share(1) >= 0.2) f._key = [steady[0].id, steady[1].id];
    else if (f.coinPH / total >= 0.5) f._key = ["coin"];
    else f._key = ["mix"];
    f._top = steady[0] ? nm(0) : null;
    f.name = f._key[0] === "mix" ? direction(f.x, f.y) + " " + f.zone + " mix"
      : f._key[0] === "coin" ? direction(f.x, f.y) + " " + f.zone + " coin farm"
      : f._key.map((_, i) => nm(i)).join(" & ");
  }
  farms.sort((a, b) => b.predGPH - a.predGPH);
  const kept = [];
  for (const f of farms) {
    const same = kept.find(k => k.zone === f.zone && k._w.map === f._w.map && k._key.join() === f._key.join()
      && Math.hypot(k._w.x - f._w.x, k._w.y - f._w.y) <= MERGE_YARDS);
    if (same) {
      same.spots = same.spots || [[same.x, same.y]];
      if (same.spots.length < 4) same.spots.push([f.x, f.y]);
      for (const m of f.mobs) if (!same.mobs.includes(m) && same.mobs.length < 8) same.mobs.push(m);
      (same.aliases = same.aliases || []).push(f.id);
      same.lvlMin = Math.min(same.lvlMin, f.lvlMin); same.lvlMax = Math.max(same.lvlMax, f.lvlMax);
      continue;
    }
    kept.push(f);
  }
  // two different farms with the same name in a zone: say which part of the zone
  const count = {}; for (const f of kept) count[f.zone + "|" + f.name] = (count[f.zone + "|" + f.name] || 0) + 1;
  // (a mix says what it pays best in; a named farm says where)
  for (const f of kept) if (count[f.zone + "|" + f.name] > 1) {
    if (/ mix$| coin farm$/.test(f.name)) { if (f._top) f.name += " - " + f._top; }
    else f.name += " - " + direction(f.x, f.y).toLowerCase();
  }
  // still the same name (two separate camps of the same mix): tell them apart by which side of each other they sit
  const again = {}; for (const f of kept) again[f.zone + "|" + f.name] = (again[f.zone + "|" + f.name] || 0) + 1;
  const groups = {};
  for (const f of kept) { const k = f.zone + "|" + f.name; if (again[k] > 1) (groups[k] = groups[k] || []).push(f); }
  for (const g of Object.values(groups)) {
    const xs = g.map(f => f._w ? f._w.x : 0), ys = g.map(f => f._w ? f._w.y : 0);
    const byX = Math.max(...xs) - Math.min(...xs) >= Math.max(...ys) - Math.min(...ys);
    g.sort((a, b) => byX ? (a._w.x - b._w.x) : (a._w.y - b._w.y));
    const labels = g.length === 2 ? (byX ? ["west", "east"] : ["north", "south"]) : g.map((_, i) => "camp " + (i + 1));
    g.forEach((f, i) => { f.name = f.name.replace(/ - [^-]+$/, "") + " - " + labels[i]; });
  }
  for (const f of kept) { delete f._key; delete f._w; delete f._top; }
  return kept;
}

// ---------------------------------------------------------------------------------- herb & ore routes
const HERB_SKILL = { Peacebloom: 1, Silverleaf: 1, Earthroot: 15, Mageroyal: 50, Briarthorn: 70, Stranglekelp: 85, Bruiseweed: 100,
  "Wild Steelbloom": 115, "Grave Moss": 120, Kingsblood: 125, Liferoot: 150, Fadeleaf: 160, Goldthorn: 170, "Khadgar's Whisker": 185,
  Wintersbite: 195, Firebloom: 205, "Purple Lotus": 210, "Arthas' Tears": 220, Sungrass: 230, Blindweed: 235, "Ghost Mushroom": 245,
  Gromsblood: 250, "Golden Sansam": 260, Dreamfoil: 270, "Mountain Silversage": 280, Plaguebloom: 285, Icecap: 290, "Black Lotus": 300 };
const ORE_SKILL = { "Copper Vein": 1, "Tin Vein": 65, "Incendicite Mineral Vein": 65, "Silver Vein": 75, "Lesser Bloodstone Deposit": 75,
  "Iron Deposit": 125, "Indurium Mineral Vein": 150, "Gold Vein": 155, "Mithril Deposit": 175, "Truesilver Deposit": 230,
  "Dark Iron Deposit": 230, "Small Thorium Vein": 245, "Rich Thorium Vein": 275 };
function nodeKind(name) {
  const base = name.replace(/^Ooze Covered /, "");
  if (HERB_SKILL[name] != null) return { kind: "herb", skill: HERB_SKILL[name] };
  for (const [k, s] of Object.entries(ORE_SKILL)) if (base === k || base.replace(/s$/, "") === k) return { kind: "ore", skill: s };
  return null;
}
function nodeFarms() {
  const goT = {};
  for (const r of q("select entry, name, type, data1, data4, data5, patch from gameobject_template order by patch")) if (r.patch <= 10) goT[r.entry] = r;
  const byZone = {};
  for (const s of q(`select guid, id, map, position_x x, position_y y, spawntimesecsmin a, spawntimesecsmax b from gameobject where map in (0,1) and ${inPatch}`)) {
    const t = goT[s.id]; if (!t || t.type !== 3) continue;
    const nk = nodeKind(t.name); if (!nk) continue;
    const loc = M.locate(s.map, s.x, s.y); if (!loc) continue;
    const k = nk.kind + "|" + loc.zone;
    const z = byZone[k] = byZone[k] || { kind: nk.kind, zone: loc.zone, map: s.map, nodes: {}, active: 0, xs: [], ys: [], resp: [] };
    const f = M.goPool(s.guid);
    z.active += f; z.xs.push(s.x); z.ys.push(s.y); z.resp.push(Math.max(60, (s.a + s.b) / 2));
    const n = z.nodes[t.name] = z.nodes[t.name] || { skill: nk.skill, active: 0, loot: t.data1, uses: Math.max(1, ((t.data4 || 0) + (t.data5 || 0)) / 2) };
    n.active += f;
  }
  const out = [];
  for (const z of Object.values(byZone)) {
    if (z.active < 6) continue;
    const pct = (a, p) => { const s = [...a].sort((x, y) => x - y); return s[Math.floor(p * (s.length - 1))]; };
    const area = (pct(z.xs, 0.95) - pct(z.xs, 0.05)) * (pct(z.ys, 0.95) - pct(z.ys, 0.05));
    const spacing = Math.sqrt(area / z.active) * 1.3; // route inefficiency
    const secs = spacing / 11 + 5;                      // 60% mount (~11 yd/s) + gather time
    const respawn = z.resp.reduce((s, x) => s + x, 0) / z.resp.length;
    const rateL = L => Math.min(3600 / secs, z.active * L * 3600 / respawn, 55) * 0.7; // cap 55 nodes/h, 30% lost to other gatherers
    const perHour = rateL(1);
    const counts = {}; let skillMax = 0, skillMin = 999;
    for (const [name, n] of Object.entries(z.nodes)) {
      const share = n.active / z.active; skillMax = Math.max(skillMax, n.skill); skillMin = Math.min(skillMin, n.skill);
      const c = M.ev(M.goLoot[n.loot]);
      for (const [id, k] of Object.entries(c)) counts[id] = (counts[id] || 0) + k * share * n.uses;
    }
    const il = itemList(counts, perHour);
    const gph = il.kept.reduce((s, r) => s + (r.rare ? 0 : r.value), 0) + il.other;
    const top = Object.entries(z.nodes).sort((a, b) => b[1].active - a[1].active).slice(0, 5).map(([n, v]) => `${n} (${v.skill})`);
    const zx = (Z => Z ? null : null)(M.zones[z.zone]);
    out.push({ id: z.kind + ":" + slug(z.zone), type: z.kind, name: (z.kind === "herb" ? "Herbs: " : "Ore: ") + z.zone, zone: z.zone,
      lvlMin: skillMin, lvlMax: skillMax, skillReq: skillMin, mobs: top, perHour: r1(perHour), unit: "nodes",
      coinPH: 0, otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept, predGPH: Math.round(gph), activeNodes: r1(z.active),
      layers: layerScale(rateL), req: { [z.kind === "herb" ? "herbalism" : "mining"]: skillMin, mainNodes: skillMax } });
  }
  return out.sort((a, b) => b.predGPH - a.predGPH);
}

// ---------------------------------------------------------------------------------- fishing
function fishFarms() {
  const area = {}; for (const r of q("select entry, map_id, zone_id, name from area_template")) area[r.entry] = r;
  const out = [];
  const CATCH_PH = 180; // ~20 s per catch including recasts and moving
  for (const [entry, rows] of Object.entries(M.fishLoot)) {
    const a = area[entry]; if (!a || (a.map_id !== 0 && a.map_id !== 1)) continue;
    const counts = M.ev(rows);
    const fishShare = Object.entries(counts).filter(([id]) => /^Raw |Fish|Snapper|Eel|Sagefish|Mightfish|Yellowtail|Salmon|Lobster|Catfish|Mackerel|Clam|Crawdad|Squid|Bass|Grouper|Pike|Trout/.test((M.items[id] || {}).name || "")).reduce((t, [, c]) => t + c, 0);
    if (fishShare < 0.5) continue; // lava, quest-only or junk tables
    const il = itemList(counts, CATCH_PH, 6);
    const gph = il.kept.reduce((s, r) => s + (r.rare ? 0 : r.value), 0) + il.other;
    const zone = a.zone_id && area[a.zone_id] ? area[a.zone_id].name : a.name;
    const fz = fishSkill(+entry);
    out.push({ id: "fish:" + slug(a.name), type: "fish", name: "Fishing: " + a.name, zone,
      req: fz != null ? { fishing: fz, fishingClean: Math.min(fz + 95, 425) } : undefined,
      mobs: [], perHour: CATCH_PH, unit: "catches", coinPH: 0, otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept, predGPH: Math.round(gph) });
  }
  // fishing schools (pools), one farm per pool and zone.
  // Classic spawns pools in groups: each spawn point (a "child" pool) rolls one of a few pool types, and a
  // zone's "master" pool keeps only max_limit of its points up at once. So a zone has far fewer live pools of
  // one kind than it has spawn points: expected live = sum over master pools of max_limit x this type's share.
  const pools = {};
  // latest template version per pool (some pools, e.g. Patch of Elemental Water, only exist from patch 7)
  const tmpl = {}; for (const t of q("select * from gameobject_template where type = 25 order by patch")) if (t.patch <= 10) tmpl[t.entry] = t;
  const childOf = {}; for (const r of q("select guid, pool_entry, chance from pool_gameobject")) childOf[r.guid] = r;
  const motherOf = {}; for (const r of q("select pool_id, mother_pool from pool_pool")) motherOf[r.pool_id] = r.mother_pool;
  const poolMax = {}; for (const r of q("select entry, max_limit from pool_template")) poolMax[r.entry] = r.max_limit;
  const kids = {}; for (const [c, m] of Object.entries(motherOf)) kids[m] = (kids[m] || 0) + 1;
  const childRows = {}; for (const r of Object.values(childOf)) (childRows[r.pool_entry] = childRows[r.pool_entry] || []).push(r);
  // a spawn's chance to be the type rolled at its point: its own chance, or an equal share of what's left
  const share = c => { const rows = childRows[c.pool_entry] || [c]; if (c.chance > 0) return c.chance / 100;
    const fixed = rows.reduce((t, r) => t + (r.chance || 0), 0), free = rows.filter(r => !(r.chance > 0)).length;
    return Math.max(0, 100 - fixed) / 100 / Math.max(1, free); };
  for (const r of q(`select guid, id, map, position_x x, position_y y, spawntimesecsmin a from gameobject where map in (0,1) and ${inPatch}`)) {
    const t = tmpl[r.id]; if (!t) continue;
    const loc = M.locate(r.map, r.x, r.y); if (!loc) continue;
    // one farm per pool, zone and loot table (Stranglethorn has Iron and Mithril trunk wreckage on different coasts)
    const k = t.name + "|" + loc.zone + (/Wreckage/.test(t.name) ? "|" + t.data1 : "");
    const p = pools[k] = pools[k] || { name: t.name, zone: loc.zone, n: 0, live: 0, loots: {}, catches: Math.max(1, (t.data2 + t.data3) / 2), respawn: 0, spots: [] };
    // expected live pools of this type from this spawn
    const c = childOf[r.guid], mother = c && motherOf[c.pool_entry];
    const live = !c ? 1 : mother ? (poolMax[mother] || 1) * share(c) / Math.max(1, kids[mother]) : share(c) * (poolMax[c.pool_entry] || 1) / Math.max(1, (childRows[c.pool_entry] || []).length);
    p.n++; p.live += live; p.respawn += Math.max(60, r.a || 300);
    p.loots[t.data1] = (p.loots[t.data1] || 0) + live;
    const sx = Math.round(loc.x * 10) / 10, sy = Math.round(loc.y * 10) / 10;
    if (!p.spots.some(s => Math.hypot(s[0] - sx, s[1] - sy) < 1.5)) p.spots.push([sx, sy]);
  }
  for (const p of Object.values(pools)) {
    if (p.n < 3 && p.live < 3) continue;
    // loot: every loot table of this pool name in the zone (Stranglethorn has Iron and Mithril trunk wreckage), by live share
    const counts = {};
    for (const [loot, w] of Object.entries(p.loots)) for (const [id, c] of Object.entries(M.ev(M.fishLoot[loot] || M.goLoot[loot]))) counts[id] = (counts[id] || 0) + c * w / p.live;
    const po = (M.OVERRIDE._pools || {})[p.name] || {};
    const avgRespawn = po.respawnMin ? po.respawnMin * 60 : p.respawn / p.n; // Forever-observed respawn beats classic
    // pool hopping: each live pool gives its casts, then a new one appears somewhere after the respawn; about a
    // minute to find it. 20% lost to other fishers. Capped at 120 casts/h (the cast time).
    // Checked against a Feralas Floating Wreckage session (65 min, ~60 trunks/h).
    const rateL = L => Math.min(120, p.live * L * p.catches * (3600 / (avgRespawn + 60)) * 0.8);
    const PH = Math.round(rateL(1));
    const fz = fishSkill(AREA_BY_NAME[p.zone]);
    const il = itemList(counts, PH, 6);
    const gph = il.kept.reduce((s, r) => s + (r.rare ? 0 : r.value), 0) + il.other;
    if (gph <= 0 || PH < 1) continue;
    // a pool full of boxes is named after its box (Mithril Bound Trunk), so you know what you're fishing for
    const box = il.kept.filter(r => !r.rare && CONTENTS[r.id] && r.value >= gph * 0.5).sort((a, b) => b.value - a.value)[0];
    const label = box ? M.items[box.id].name.replace(/ Trunk$/, " Trunks") + " - " + p.name.replace(/^Floating /, "").toLowerCase() : p.name;
    // spots: spread over the zone, at most 40 (the map draws them all)
    const spots = p.spots.slice(0, 40);
    const twins = Object.values(pools).filter(o => o.name === p.name && o.zone === p.zone && (o.n >= 3 || o.live >= 3)).length;
    out.push({ id: "fish:" + slug(p.name) + ":" + slug(p.zone) + (twins > 1 && box ? ":" + slug(M.items[box.id].name) : ""), type: "fish", pool: slug(p.name), name: label, zone: p.zone, mobs: [Math.round(p.live * 10) / 10 + " live of " + spots.length + " spots"],
      spots, x: spots[0][0], y: spots[0][1], livePools: Math.round(p.live * 10) / 10,
      layers: layerScale(rateL), req: fz != null ? { fishing: fz, fishingClean: Math.min(fz + 95, 425) } : undefined,
      respawnMin: Math.round(avgRespawn / 60), castsPerPool: p.catches,
      warning: po.warning, perHour: PH, unit: "catches", coinPH: 0, otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept, predGPH: Math.round(gph) });
  }
  // every zone of a pool that pays (8g/h+ by the model); otherwise only its best zone, so fish schools don't flood the list
  const seenName = new Set(), seenZone = new Set();
  return out.sort((a, b) => b.predGPH - a.predGPH).filter(f => {
    const kz = f.name + "|" + f.zone; if (seenZone.has(kz)) return false;
    if (f.pool && seenName.has(f.name) && f.predGPH < 80000) return false;
    seenZone.add(kz); seenName.add(f.name); return true; }).slice(0, 60);
}

// ---------------------------------------------------------------------------------- solo dungeon routes
// Hand-written routes (tools/farmgen/solo_routes.json), priced from exactly the mobs each route kills or pickpockets.
const NICK = { "Blackrock Depths": "BRD", "Dire Maul": "DM", "Zul'Farrak": "ZF", "Maraudon": "Mara", "Uldaman": "Ulda",
  "Razorfen Downs": "RFD", "Razorfen Kraul": "RFK", "Scarlet Monastery": "SM", "Stratholme": "Strat", "Scholomance": "Scholo",
  "The Temple of Atal'Hakkar": "ST", "Shadowfang Keep": "SFK", "Wailing Caverns": "WC", "Gnomeregan": "Gnomer", "Blackfathom Deeps": "BFD",
  "The Stockade": "Stocks", "Ragefire Chasm": "RFC", "The Deadmines": "Deadmines" };
// Undermine Reals drop from level 55+ dungeon bosses (once per boss per day); routes there say they aren't counted
const REALS_DUNGEONS = new Set(["Blackrock Depths", "Dire Maul", "Stratholme", "Scholomance", "Blackrock Spire", "The Temple of Atal'Hakkar", "Sunken Temple"]);
const RUNS_CAP = 5; // WoW Forever: 5 instance entries per hour
function soloRoutes() {
  const spec = JSON.parse(fs.readFileSync(path.join(__dirname, "farmgen", "solo_routes.json"), "utf8"));
  const byName = n => q("select entry, pickpocket_loot_id, gold_min, gold_max from creature_template where name = ? order by patch desc limit 1", n)[0];
  const out = [];
  for (const r of spec.routes) {
    const counts = {}; let coin = 0, kills = 0, picks = 0, lvlMax = 0;
    const add = (src, mult) => { for (const [id, c] of Object.entries(src)) counts[id] = (counts[id] || 0) + c * mult; };
    for (const k of r.kill || []) {
      const t = byName(k.mob); if (!t) throw new Error(r.id + ": unknown mob " + k.mob);
      const v = M.mob(t.entry, { allowElite: true }); if (!v) continue;
      const n = k.count === "all" ? q("select count(*) c from creature where id = ? and " + inPatch, t.entry)[0].c : k.count;
      kills += n; coin += v.coin * n; add(v.counts, n); lvlMax = Math.max(lvlMax, v.lvlMax);
    }
    for (const k of r.pickpocket || []) {
      const t = byName(k.mob); if (!t || !t.pickpocket_loot_id) throw new Error(r.id + ": no pickpocket loot for " + k.mob);
      const rows = q(`select * from pickpocketing_loot_template where entry = ? and ${inPatch}`, t.pickpocket_loot_id);
      // pickpocketing also rolls the mob's coin range (MaNGOS-family servers); the kill coin is separate
      picks += k.count; add(M.ev(rows), k.count); coin += (t.gold_min + t.gold_max) / 2 * k.count;
    }
    for (const k of r.chest || []) {
      const go = q("select data1 from gameobject_template where name = ? and type = 3 order by patch desc limit 1", k.object)[0];
      if (!go || !M.goLoot[go.data1]) throw new Error(r.id + ": no chest loot for " + k.object);
      add(M.ev(M.goLoot[go.data1]), k.count);
    }
    // a run guide (Shmoney/Guide.lua): the shared steps of its base (solo_routes.json "guides"), minus the ones
    // this route skips, with this route's tip first on the steps it has one for
    let guide;
    if (r.guide) {
      const b = spec.guides[r.guide.base]; if (!b) throw new Error(r.id + ": unknown guide base " + r.guide.base);
      const skip = new Set(r.guide.skip || []), tips = r.guide.tips || {};
      for (const id of [...skip, ...Object.keys(tips)]) if (!b.steps.some(x => x.id === id)) throw new Error(r.id + ": no guide step " + id);
      guide = { instance: b.instance, name: b.name, entrance: b.entrance ? { ...b.entrance } : undefined,
        steps: b.steps.filter(x => !skip.has(x.id)).map(x => ({ t: x.t, boss: x.boss, out: x.out || undefined, fights: x.fights,
          tip: [tips[x.id], x.tip].filter(Boolean).join(" ") || undefined })) };
    }
    const runsPH = Math.min(RUNS_CAP, 60 / r.runMinutes);
    const il = itemList(counts, runsPH, 8);
    const perRun = coin + itemList(counts, 1, 99).kept.reduce((s, x) => s + (x.rare ? 0 : x.value), 0) + itemList(counts, 1, 99).other;
    out.push({ id: "dungeon:" + r.id, type: "dungeon", name: r.name, zone: r.dungeon, instanceMap: r.map || undefined,
      lvlMin: r.minLevel, lvlMax: Math.max(lvlMax, r.minLevel), classes: r.classes, profession: r.profession,
      mobs: [(kills ? kills + " kills" : "") + (picks ? (kills ? ", " : "") + picks + " pickpockets" : "") || "no classic data"],
      steps: r.steps || (guide && guide.steps.map(x => x.t)), guide, warning: [r.warning, REALS_DUNGEONS.has(r.dungeon) ? "Undermine Reals from the bosses aren't counted (once per boss per day)." : null].filter(Boolean).join(" ") || undefined, reportedGPH: r.reported, reportedText: r.reportedText, source: r.source, requires: r.requires,
      runMinutes: r.runMinutes, perHour: r1(runsPH), unit: "runs",
      coinPH: Math.round(coin * runsPH), otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept,
      predPerRun: Math.round(perRun), predGPH: Math.round(perRun * runsPH), killsPerRun: kills });
  }
  const mid = f => f.reportedGPH ? (f.reportedGPH[0] + f.reportedGPH[1]) / 2 * 1e4 : f.predGPH;
  return out.sort((a, b) => mid(b) - mid(a));
}

// ---------------------------------------------------------------------------------- low-level dungeons at 60
// Instances whose mobs are all level 50 or lower: a level 60 of any class can full-clear them solo.
// Run time = 3 min in/out + ~12 s per mob (pull, kill, loot); max 5 runs/hour. Rare spawns are left out.
const LOW_REPORTED = { "Scarlet Monastery": [10, 15], // player reports on Forever (pixelnitro.com)
  "Zul'Farrak": [55, 85] }; // Fury Warrior clears, Dec 2026 (leprestore.com, rankedboost.com)
const LOW_NOTES = { "Uldaman": "Forever: Obsidian Sentinel blues now sell for half vendor price (hotfix Nov 23).",
  "Zul'Farrak": "Reported best on a geared Fury Warrior (55-85 g/h, more with Enchanting to disenchant the boss greens). The Classic mage graveyard kite doesn't work on Forever: Frost Nova breaks on Blizzard damage and slows were cut." };
function lowLevelClears() {
  const maps = {}; for (const r of q("select entry, map_type, map_name from map_template order by patch")) maps[r.entry] = r;
  const out = [];
  for (const m of Object.values(maps)) {
    if (m.map_type !== 1 || /unused|test|cashtest/i.test(m.map_name) || m.map_name === "Caverns of Time") continue;
    const counts = {}; let coin = 0, kills = 0, lmin = 99, lmax = 0;
    for (const s of q(`select id from creature where map = ? and ${inPatch}`, m.entry)) {
      const v = M.mob(s.id, { allowElite: true }); if (!v || v.rank === 2 || v.rank === 4) continue;
      kills++; coin += v.coin; lmin = Math.min(lmin, v.lvlMin); lmax = Math.max(lmax, v.lvlMax);
      for (const [id, c] of Object.entries(v.counts)) counts[id] = (counts[id] || 0) + c;
    }
    if (!kills || lmax > 50) continue;
    const runMin = Math.round((3 + kills * 12 / 60) * 2) / 2;
    const runsPH = Math.min(RUNS_CAP, 60 / runMin);
    const il = itemList(counts, runsPH, 8);
    const all = itemList(counts, 1, 99);
    const perRun = coin + all.kept.reduce((t, x) => t + (x.rare ? 0 : x.value), 0) + all.other;
    out.push({ id: "dungeon:clear-" + slug(m.map_name), type: "dungeon", name: "Solo " + (NICK[m.map_name] || m.map_name) + " full clear", zone: m.map_name, instanceMap: m.entry,
      lvlMin: 60, lvlMax: 60, mobs: [kills + " kills"], lowLevel: true,
      reportedGPH: LOW_REPORTED[m.map_name], warning: LOW_NOTES[m.map_name],
      requires: ["Any level 60 (mobs " + lmin + "-" + lmax + "). AoE classes clear it fastest."],
      steps: ["Clear everything, loot it all, vendor greys and the boss gear.", "Reset outside. Forever allows 5 entries per hour."],
      runMinutes: runMin, perHour: r1(runsPH), unit: "runs",
      coinPH: Math.round(coin * runsPH), otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept,
      predPerRun: Math.round(perRun), predGPH: Math.round(perRun * runsPH), killsPerRun: kills });
  }
  return out.sort((a, b) => b.predGPH - a.predGPH);
}

// (old: value of a full clear of every instance - replaced by soloRoutes, kept for reference)
function dungeonFarms() {
  const maps = {}; for (const r of q("select entry, map_type, map_name, player_limit from map_template order by patch")) maps[r.entry] = r;
  const out = [];
  for (const m of Object.values(maps)) {
    if (m.map_type !== 1 || /unused|test|cashtest/i.test(m.map_name) || m.map_name === "Caverns of Time") continue;
    const counts = {}; let coin = 0, kills = 0, elites = 0, lmin = 99, lmax = 0;
    for (const s of q(`select id from creature where map = ? and ${inPatch}`, m.entry)) {
      const v = M.mob(s.id, { allowElite: true }); if (!v) continue;
      kills++; if (v.rank > 0) elites++; coin += v.coin; lmin = Math.min(lmin, v.lvlMin); lmax = Math.max(lmax, v.lvlMax);
      for (const [id, c] of Object.entries(v.counts)) counts[id] = (counts[id] || 0) + c;
    }
    if (!kills) continue;
    const il = itemList(counts, 1);
    const perRun = coin + il.kept.reduce((s, r) => s + (r.rare ? 0 : r.value), 0) + il.other;
    out.push({ id: "dungeon:" + slug(m.map_name), type: "dungeon", name: m.map_name + " (full clear)", zone: m.map_name, instanceMap: m.entry,
      lvlMin: lmin, lvlMax: lmax, mobs: [kills + " kills, " + elites + " elite/boss"], perHour: null, perRun: 1, unit: "runs",
      coinPR: Math.round(coin), otherPR: Math.round(il.other), rareOtherPR: Math.round(il.rareOther), items: il.kept, predPerRun: Math.round(perRun), killsPerRun: kills });
  }
  return out.sort((a, b) => b.predPerRun - a.predPerRun);
}

// Items that only ever come as an uncommon extra (< 25% per gather) from herb/ore nodes or skinning.
function scarceIDs() {
  const low = {}, common = new Set();
  const scan = c => { for (const [id, k] of Object.entries(c)) (k < 0.25 ? (low[id] = true) : common.add(id)); };
  for (const r of q("select name, data1 from gameobject_template where type = 3")) if (nodeKind(r.name) && M.goLoot[r.data1]) scan(M.ev(M.goLoot[r.data1]));
  for (const r of q("select distinct skinning_loot_id l from creature_template where skinning_loot_id > 0")) {
    const rows = q(`select * from skinning_loot_template where entry = ? and ${inPatch}`, r.l); if (rows.length) scan(M.ev(rows)); }
  return Object.keys(low).filter(id => !common.has(id) && M.items[id] && M.items[id].quality > 0 && M.items[id].class === 7).map(Number).sort((a, b) => a - b);
}

// ---------------------------------------------------------------------------------- mob notes
// Every open-world mob in a zone that has a farm: what one kill is worth (coin + loot + skins at today's prices,
// repriced roughly in game) and what it does that hurts a solo farmer (stuns, interrupts, silences, fears,
// polymorphs, summons). The addon shows this on the mob's tooltip and marks farm mobs on their nameplates.
function mobNotes(farmZones, farmMobs) {
  const AURA = { 12: "stuns", 27: "silences", 7: "fears", 5: "confuses" };
  const spellTags = {};
  const tagsOf = sp => {
    if (sp in spellTags) return spellTags[sp];
    const t = q("select effect1, effect2, effect3, effectApplyAuraName1 a1, effectApplyAuraName2 a2, effectApplyAuraName3 a3, mechanic from spell_template where entry = ? order by build desc limit 1", sp)[0];
    const out = [];
    if (t) {
      for (const e of [t.effect1, t.effect2, t.effect3]) { if (e === 68) out.push("interrupts"); if (e === 28 || e === 41 || e === 56) out.push("summons help"); }
      for (const a of [t.a1, t.a2, t.a3]) if (AURA[a]) out.push(AURA[a]);
      if (t.mechanic === 17) out.push("polymorphs");
    }
    return (spellTags[sp] = out);
  };
  const out = {};
  const seen = new Set();
  // a spawn can be one of up to five creatures (id..id5)
  for (const row of q(`select id, id2, id3, id4, id5, map, position_x x, position_y y from creature where map in (0,1) and ${inPatch}`))
  for (const id of [row.id, row.id2, row.id3, row.id4, row.id5]) {
    const s = { id, map: row.map, x: row.x, y: row.y };
    if (!id || seen.has(s.id)) continue; seen.add(s.id);
    const t = M.tmpl[s.id]; if (!t || t.level_max < 10) continue;
    const loc = M.locate(s.map, s.x, s.y); if (!loc || !farmZones.has(loc.zone)) continue;
    const v = M.mob(s.id, { allowElite: true }); if (!v) continue;
    const tags = new Set();
    if (t.spell_list_id) { const r = q("select * from creature_spells where entry = ?", t.spell_list_id)[0];
      if (r) for (let i = 1; i <= 8; i++) if (r["spellId_" + i]) for (const x of tagsOf(r["spellId_" + i])) tags.add(x); }
    if (t.rank === 1 || t.rank === 2) tags.add("elite");
    const note = (M.OVERRIDE._mobNotes || {})[t.name]; if (note) tags.add(note); // player reports
    // n: the name, only for mobs on a farm's kill list (the farm card shows their worth by name)
    out[s.id] = { v: Math.round(v.total), t: tags.size ? [...tags].join(", ") : undefined, n: farmMobs.has(t.name) ? t.name : undefined };
  }
  return out;
}

// ---------------------------------------------------------------------------------- write Lua
function lua(v, ind = "") {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "boolean") return v ? "true" : "false";
  if (typeof v === "number") return Number.isFinite(v) ? String(Math.round(v * 100) / 100) : "nil";
  if (typeof v === "string") return '"' + v.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"';
  if (Array.isArray(v)) return "{" + v.map(x => lua(x, ind)).join(",") + "}";
  return "{" + Object.entries(v).filter(([, x]) => x !== undefined && x !== null).map(([k, x]) => (/^[a-zA-Z_]\w*$/.test(k) ? k : /^[0-9]+$/.test(k) ? "[" + k + "]" : "[" + lua(k) + "]") + "=" + lua(x, ind)).join(",") + "}";
}
// ---------------------------------------------------------------------------------- untested leads
// Sleeper candidates from the AH/world scans (overrides.json "_untested"), shown under the Untested filter until
// sessions confirm them. Each spec: id, name, zone, mobs (names), optional x/y/r (map %, else the whole zone),
// ks/ke (seconds per non-elite/elite kill incl. loot), maxKills (travel-limited loops), note, warning.
// Calibration: classic loot tables overstate Forever; the Scorpok camp measured 50g/h against 70 modelled.
// Travel: you ride between spawns, so every kill also costs the walk to the next one (spacing at ~8 yd/s).
const UNTESTED_DROP_CAL = 0.72, TRAVEL_YPS = 8;
function untestedFarms() {
  const out = [];
  for (const sp of M.OVERRIDE._untested || []) {
    const want = new Set(sp.mobs); const by = {}; const pts = [];
    for (const s of q(`select guid, id, id2, id3, id4, id5, map, position_x x, position_y y, spawntimesecsmin a, spawntimesecsmax b from creature where map in (0,1) and ${inPatch}`)) {
      const ids = [s.id, s.id2, s.id3, s.id4, s.id5].filter(Boolean);
      const hit = ids.filter(id => M.tmpl[id] && want.has(M.tmpl[id].name)); if (!hit.length) continue;
      const l = M.locate(s.map, s.x, s.y); if (!l || l.zone !== sp.zone) continue;
      if (sp.r && Math.hypot(l.x - sp.x, l.y - sp.y) > sp.r) continue;
      if (q("select 1 from game_event_creature where guid = ?", s.guid).length) continue;
      pts.push([+l.x, +l.y]); (sp._w = sp._w || []).push([s.x, s.y]);
      for (const id of hit) {
        const v = M.mob(id, { allowElite: true }); if (!v) continue;
        const b = by[id] = by[id] || { v, rate: 0 };
        b.rate += M.creaturePool(s.guid) / ids.length * 3600 / Math.max(60, (s.a + s.b) / 2);
      }
    }
    const mobs = Object.values(by); if (!mobs.length) { console.warn("untested: no spawns for " + sp.id); continue; }
    // spacing between spawns: the yards of the spawn area shared out per spawn
    const wx = sp._w.map(w => w[0]), wy = sp._w.map(w => w[1]);
    const area = Math.max(1, (Math.max(...wx) - Math.min(...wx)) * (Math.max(...wy) - Math.min(...wy)));
    const travel = Math.sqrt(area / sp._w.length) / TRAVEL_YPS;
    const secs = v => (v.rank ? sp.ke || 60 : sp.ks || 20) + (v.skinnable ? 3 : 0) + travel;
    mobs.sort((a, b) => b.v.total / secs(b.v) - a.v.total / secs(a.v));
    let budget = 3600, kills = 0, coin = 0, skinK = 0; const counts = {}; const lv = [];
    const cap = sp.maxKills || Infinity;
    for (const b of mobs) {
      const k = Math.min(b.rate, budget / secs(b.v), cap - kills); if (k <= 0) break;
      budget -= k * secs(b.v); kills += k; coin += k * b.v.coin * UNTESTED_DROP_CAL; if (b.v.skinnable) skinK += k; lv.push(b.v.lvlMin, b.v.lvlMax);
      for (const [id, c] of Object.entries(b.v.counts)) counts[id] = (counts[id] || 0) + c * k * UNTESTED_DROP_CAL;
    }
    console.log(`  untested ${sp.id}: ${sp._w.length} spawns, ${Math.round(travel)}s travel/kill, ${Math.round(kills)} kills/h`);
    // spots: the busiest 5%-cells, most first (the map overlay and route waypoints use them)
    const cells = {};
    for (const [x, y] of pts) { const k = Math.round(x / 5) + ":" + Math.round(y / 5); const c = cells[k] = cells[k] || { n: 0, x: 0, y: 0 }; c.n++; c.x += x; c.y += y; }
    const spots = Object.values(cells).sort((a, b) => b.n - a.n).slice(0, sp.spots || 12).map(c => [r1(c.x / c.n), r1(c.y / c.n)]);
    const il = itemList(counts, 1);
    const val = coin + il.other + il.kept.filter(i => !i.rare).reduce((t, i) => t + i.value, 0);
    const lvMax = Math.max(...lv); const skin = skinK > kills * 0.3;
    out.push({ id: sp.id, type: "mob", untested: true, name: sp.name, zone: sp.zone, x: sp.x ?? spots[0][0], y: sp.y ?? spots[0][1], spots,
      lvlMin: Math.min(...lv), lvlMax: lvMax, mobs: sp.mobs, perHour: r1(kills), unit: "kills",
      coinPH: Math.round(coin), otherPH: Math.round(il.other), rareOtherPH: Math.round(il.rareOther), items: il.kept,
      skinning: skin, req: skin ? { skinning: skinReq(lvMax) } : undefined, predGPH: Math.round(val),
      untestedNote: sp.note, warning: sp.warning,
      // a lead players have already reported numbers for is a real farm: it shows under All, reported first
      ...(sp.reported ? { untested: undefined, reportedGPH: sp.reported, source: sp.source, note: sp.note } : {}) });
  }
  return out;
}

// Dungeons and raids nobody has written a farm for (new raids, 5-man trash runs): straight from the sessions
// players tracked inside them (Shmoney auto-starts an "instance:<id>" session there). Per hour, your share.
const INSTANCE_MIN_SESSIONS = 2, INSTANCE_MIN_HOURS = 1;
function instanceFarms(have) {
  const out = [];
  for (const [id, m] of Object.entries(M.measured)) {
    if (!id.startsWith("instance:") || !m.instance || have.has(id)) continue;
    if (m.sessions < INSTANCE_MIN_SESSIONS || m.hours < INSTANCE_MIN_HOURS) continue; // a quick quest run isn't a farm
    const raid = m.instance.kind === "raid";
    const items = (m.items || []).map(([iid, per, rare, value]) => ({ id: iid, perHour: per, rare: !!rare, value }));
    out.push({ id, type: "dungeon", measuredOnly: true, raid: raid || undefined, name: m.instance.name + (raid ? " trash (raid)" : ` (${m.instance.max > 5 ? m.instance.max : 5}-man)`),
      zone: m.instance.name, perHour: m.kills, unit: "kills", coinPH: m.coinPH || 0, otherPH: m.otherPH || 0, rareOtherPH: m.rareOtherPH || 0,
      items, group: m.group, predGPH: Math.round((m.coinPH || 0) + (m.otherPH || 0) + items.filter(i => !i.rare).reduce((t, i) => t + i.value, 0)),
      warning: `Measured only: ${m.sessions} session${m.sessions === 1 ? "" : "s"}, ${m.hours} h, in groups of about ${m.group}. Gold is your share (coin split, items you won).` });
  }
  return out;
}

// Spots in the order you'd swim/ride them: nearest-neighbour then 2-opt. Spots strung along a coast make an
// open path (out and back: no line across the land back to the start); a camp or a ring of pools stays a loop.
function orderSpots(pts) {
  const n = pts.length;
  if (n < 3) return { spots: pts, open: false };
  const d = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const len = (o, closed) => { let t = 0; for (let i = 0; i + 1 < o.length; i++) t += d(o[i], o[i + 1]); return closed ? t + d(o[o.length - 1], o[0]) : t; };
  const twoOpt = (o, closed) => {
    for (let improved = true; improved;) {
      improved = false;
      for (let i = 0; i < n - 1; i++) for (let k = i + 1; k < n; k++) {
        const r = o.slice(0, i).concat(o.slice(i, k + 1).reverse(), o.slice(k + 1));
        if (len(r, closed) < len(o, closed) - 1e-9) { o = r; improved = true; }
      }
    }
    return o;
  };
  let bestOpen = null;
  for (let s = 0; s < n; s++) {
    const left = pts.slice(), o = [left.splice(s, 1)[0]];
    while (left.length) { let j = 0; left.forEach((p, i) => { if (d(o[o.length - 1], p) < d(o[o.length - 1], left[j])) j = i; }); o.push(left.splice(j, 1)[0]); }
    if (!bestOpen || len(o) < len(bestOpen)) bestOpen = o;
  }
  const open = twoOpt(bestOpen, false), closed = twoOpt(bestOpen.slice(), true);
  // a loop unless closing it costs a lot more than going back the way you came isn't worth
  const isOpen = len(closed, true) > len(open) * 1.35;
  return { spots: (isOpen ? open : closed).map(p => [p[0], p[1]]), open: isOpen };
}

const farms0 = [...mobFarms(), ...nodeFarms(), ...fishFarms(), ...soloRoutes(), ...lowLevelClears(), ...untestedFarms()];
for (const f of farms0) {
  if (!f.spots || f.spots.length < 3) continue;
  const o = orderSpots(f.spots);
  f.spots = o.spots; if (o.open) f.openPath = true;
  if (f.type === "fish" || f.untested) { f.x = f.spots[0][0]; f.y = f.spots[0][1]; }
}
const farms = [...farms0, ...instanceFarms(new Set(farms0.map(f => f.id)))];
// names players know a farm by, where the automatic name doesn't say it (overrides.json "_names": id -> name)
for (const f of farms) { const n = (M.OVERRIDE._names || {})[f.id]; if (n) f.name = n; }
const itemNames = {};
for (const f of farms) {
  f.map = M.uiMapID[f.zone];
  if (f.guide && f.guide.entrance) f.guide.entrance.map = M.uiMapID[f.guide.entrance.zone];
  f.items = f.items.map(r => { itemNames[r.id] = (M.items[r.id] || {}).name; return [r.id, r1(r.perHour), r.rare ? 1 : 0, Math.round(r.value)]; });
  const ms = M.measured[f.id]; if (ms) f.measured = ms;
}
// what's inside the boxes the farms drop (the loot tab lists it under the box); their items need names too
const boxOut = {};
for (const id of Object.keys(itemNames)) if (BOXES[id]) {
  boxOut[id] = BOXES[id];
  for (const [it] of BOXES[id].i) itemNames[it] = itemNames[it] || (M.items[it] || {}).name;
}
const header = `-- Shmoney farm list. GENERATED by tools/gen_farms.js on ${new Date().toISOString()} - do not edit.
-- Sources: vMaNGOS classic world DB (spawns, respawns, loot, coin), Forever-measured drop rates where
-- known, TSM region sale prices + Auctionator scan (used only for ranking; the addon reprices live).
-- items = { itemID, unitsPerHour (per run for dungeons), rare(1/0), valueAtGenTime(copper) }
local _, ns = ...
ns.FARMS_GENERATED = ${Math.floor(Date.now() / 1000)}
`;
const body = "ns.FARMS = {\n" + farms.map(f => "  " + lua(f)).join(",\n") + "\n}\nns.FARM_ITEM_NAMES = " + lua(itemNames) + "\n"
  + "-- scarce gathering materials (Bountiful Harvest): uncommon extra drops from herb/ore nodes and skinning\nns.FARM_SCARCE = {"
  + scarceIDs().map(id => `[${id}]=true`).join(",") + "}\n"
  + "-- open-world mobs in farm zones: v = copper per kill at generation, t = what it does to you\nns.MOBS = " + lua(mobNotes(new Set(farms.filter(f => f.type === "mob").map(f => f.zone)), new Set(farms.filter(f => f.type === "mob").flatMap(f => f.mobs)))) + "\n"
  + "-- openable containers: expected contents value (items + coin), used in predictions only\nns.FARM_CONTENTS = " + lua(CONTENTS) + "\n"
  + "-- what's inside them: c = coin per box, i = { {itemID, expected per box}, ... } (repriced live)\nns.FARM_BOX = " + lua(boxOut) + "\n"
  + "-- vendor sell prices, used until the client has the item cached\nns.ITEM_SELL = " + lua(Object.fromEntries(Object.keys(itemNames).map(id => [id, (M.items[id] || {}).sell_price || 0]))) + "\n"
  + "-- region sold per day at generation (TSM), for the slow-seller discount when TSM isn't installed\nns.ITEM_SOLD = "
  + lua(Object.fromEntries(Object.keys(itemNames).filter(id => M.soldPerDay(id) != null).map(id => [id, Math.round(M.soldPerDay(id) * 100) / 100]))) + "\n"
  + "-- grey items: always vendor price (their AH sales are mostly RMT gold transfers)\nns.FARM_JUNK = {"
  + Object.keys(itemNames).filter(id => (M.items[id] || {}).quality === 0).map(id => `[${id}]=true`).join(",") + "}\n";
fs.writeFileSync(path.join(ROOT, "Shmoney", "Data_Farms.lua"), header + body);
const by = {}; for (const f of farms) by[f.type] = (by[f.type] || 0) + 1;
console.log("wrote Shmoney/Data_Farms.lua:", JSON.stringify(by));
const show = (t, k) => farms.filter(f => f.type === t).slice(0, 6).forEach(f => console.log(`  ${t.padEnd(7)} ${((f[k] || 0) / 1e4).toFixed(1).padStart(6)}g  ${f.name} [${f.zone} ${f.x ?? ""},${f.y ?? ""}]`));
show("mob", "predGPH"); show("herb", "predGPH"); show("ore", "predGPH"); show("fish", "predGPH"); show("dungeon", "predGPH");
