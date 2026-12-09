// Collects Shmoney session codes ("SHM1:...") and turns them into measured farm rates.
// Usage: node tools/ingest_sessions.js [files with pasted codes...]
//   Always also reads your own SavedVariables (WTF/Account/*/SavedVariables/Shmoney.lua).
//   Codes are stored (deduplicated) in data/sessions.jsonl; aggregates go to data/measured.json,
//   which tools/gen_farms.js bakes into the farm list. Re-run gen_farms afterwards.
"use strict";
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const ROOT = path.resolve(__dirname, "..");
const WOW = process.env.WOW_PATH || "E:/World of Warcraft/_forever_";
const DATA = process.env.SHM_DATA || path.join(ROOT, "data");
const STORE = path.join(DATA, "sessions.jsonl");
const OUT = path.join(DATA, "measured.json");
const MIN_SECS = +(process.env.SHM_MIN_SECS || 300); // sessions shorter than 5 minutes are too noisy

function decode(code) {
  const json = Buffer.from(code.slice(5), "base64").toString("utf8");
  const s = JSON.parse(json);
  if (s.v !== 1 || !s.farm || !(s.secs > 0)) throw new Error("bad session");
  return s;
}

function findCodes(text) { return text.match(/SHM1:[A-Za-z0-9+/=]+/g) || []; }

// ------------------------------------------------------------------ collect
const sources = process.argv.slice(2);
const READ_SAVED = !process.env.SHM_NO_SAVED;
if (READ_SAVED) try {
  const acct = path.join(WOW, "WTF", "Account");
  for (const a of fs.readdirSync(acct)) {
    const f = path.join(acct, a, "SavedVariables", "Shmoney.lua");
    if (fs.existsSync(f)) sources.push(f);
  }
} catch (e) { /* no WoW install here */ }

const known = new Map();
if (fs.existsSync(STORE)) for (const line of fs.readFileSync(STORE, "utf8").split("\n")) {
  if (!line.trim()) continue;
  const r = JSON.parse(line); known.set(r.hash, r);
}
let added = 0, bad = 0;
for (const src of sources) {
  for (const code of findCodes(fs.readFileSync(src, "utf8"))) {
    const hash = crypto.createHash("sha1").update(code).digest("hex").slice(0, 16);
    if (known.has(hash)) continue;
    try { known.set(hash, { hash, s: decode(code) }); added++; } catch (e) { bad++; }
  }
}
fs.mkdirSync(path.dirname(STORE), { recursive: true });
fs.writeFileSync(STORE, [...known.values()].map(r => JSON.stringify(r)).join("\n") + "\n");
console.log(`sessions: ${known.size} stored (${added} new, ${bad} unreadable) from ${sources.length} source(s)`);

// ------------------------------------------------------------------ aggregate
const { load } = require("./farmgen/model.js");
const M = load();
// new items (raid loot the database doesn't have): what players' clients said about them; AH = median seen
const seenAll = {};
for (const { s } of known.values()) for (const [id, x] of Object.entries(s.seen || {})) {
  const o = seenAll[id] = seenAll[id] || Object.assign({}, x, { ahs: [] });
  if (x.ah > 0) o.ahs.push(x.ah);
}
for (const o of Object.values(seenAll)) { const a = o.ahs.sort((p, q) => p - q); o.ah = a.length ? a[a.length >> 1] : undefined; delete o.ahs; }
const newIDs = new Set(Object.keys(seenAll).filter(id => !M.items[id] || M.items[id].seen));
M.addSeen(seenAll);
const byFarm = {};
for (const { s } of known.values()) {
  if (s.secs < MIN_SECS) continue;
  (byFarm[s.farm] = byFarm[s.farm] || []).push(s);
}
const units = s => s.type === "herb" ? s.gathers.herb : s.type === "ore" ? s.gathers.ore : s.type === "fish" ? s.gathers.fish : s.type === "dungeon" ? s.runs : s.kills;
// Fast auto loot (Leatrix Plus, ForeverFishing) hid most catches from Shmoney up to 1.0.1: a fishing session under
// 30 catches/h didn't count them, so it says nothing about catches/h (its gold still counts).
const unitsKnown = s => !(s.type === "fish" && (s.gathers.fish || 0) / (s.secs / 3600) < 30);
const measured = {};
for (const [farm, list] of Object.entries(byFarm)) {
  const isRun = list[0].type === "dungeon";
  const secs = list.reduce((t, s) => t + s.secs, 0), hours = secs / 3600;
  const u = list.reduce((t, s) => t + (units(s) || 0), 0);
  const countable = list.filter(unitsKnown), uK = countable.reduce((t, s) => t + (units(s) || 0), 0);
  const hK = countable.reduce((t, s) => t + s.secs, 0) / 3600;
  const denom = isRun ? Math.max(1, u) : hours; // per run for dungeons, per hour otherwise
  const coin = list.reduce((t, s) => t + (s.coin || 0), 0);
  const items = {};
  for (const s of list) for (const [id, n] of Object.entries(s.items || {})) items[id] = (items[id] || 0) + n;
  const rows = Object.entries(items).map(([id, n]) => {
    const per = n / denom, pr = M.price(id), perUnit = u ? n / u : 0;
    const rare = perUnit < 0.02 || (M.items[id] && M.items[id].class === 9);
    return { id: +id, per, rare, value: per * pr.p };
  }).sort((a, b) => b.value - a.value);
  const steady = rows.filter(r => !r.rare), rare = rows.filter(r => r.rare);
  const kept = steady.slice(0, 10).concat(rare.slice(0, 3));
  const other = steady.slice(10).reduce((t, r) => t + r.value, 0), rareOther = rare.slice(3).reduce((t, r) => t + r.value, 0);
  const bySpec = {};
  for (const s of countable) {
    const k = `${s.spec} ${s.class}`;
    const b = bySpec[k] = bySpec[k] || { sessions: 0, hours: 0, units: 0 };
    b.sessions++; b.hours += s.secs / 3600; b.units += units(s) || 0;
  }
  for (const b of Object.values(bySpec)) { b.perHour = Math.round(b.units / Math.max(b.hours, 1e-9) * 10) / 10; b.hours = Math.round(b.hours * 100) / 100; delete b.units; }
  const per = isRun ? "PR" : "PH";
  measured[farm] = {
    sessions: list.length, hours: Math.round(hours * 100) / 100, perHour: hK > 0 ? Math.round(uK / hK * 10) / 10 : undefined,
    ["coin" + per]: Math.round(coin / denom), ["other" + per]: Math.round(other), ["rareOther" + per]: Math.round(rareOther),
    items: kept.map(r => [r.id, Math.round(r.per * 10) / 10, r.rare ? 1 : 0, Math.round(r.value)]), bySpec,
  };
  const seen = Object.fromEntries(kept.filter(r => newIDs.has(String(r.id))).map(r => [r.id, seenAll[r.id]]));
  if (Object.keys(seen).length) measured[farm].seen = seen;
  // dungeon/raid sessions (auto-started inside, "instance:<id>"): which instance, and the usual group size
  const inst = list.find(s => s.instance);
  if (inst) {
    const groups = list.map(s => s.group || 1).sort((a, b) => a - b);
    Object.assign(measured[farm], { instance: { name: inst.instance.name, kind: inst.instance.kind, max: inst.instance.max },
      group: groups[Math.floor(groups.length / 2)], kills: Math.round(list.reduce((t, s) => t + (s.kills || 0), 0) / hours * 10) / 10 });
  }
}
fs.writeFileSync(OUT, JSON.stringify(measured, null, 1));
console.log(`measured farms: ${Object.keys(measured).length} -> ${path.relative(ROOT, OUT)}. Now run: node tools/gen_farms.js`);
for (const [farm, m] of Object.entries(measured)) console.log(`  ${farm}: ${m.sessions} sessions, ${m.hours} h, ${m.perHour}/h`);
