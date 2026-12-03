// Shmoney: cost to level each crafting profession 1-300 at current AH prices.
//   reagents/recipes : data/legacy/Data_API.lua (Blizzard Game Data API, Forever)
//   routes           : tools/routes.json (Wowhead Forever leveling guides)
//   prices           : Auctionator's saved price DB for your realm (decoded by read_auctionator.js)
// Usage: node tools/levelcost.js <auctionator.json> [realm] [out.md]
const fs = require("fs"), path = require("path");
const root = path.resolve(__dirname, "..", "..");
const auc = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const realm = process.argv[3] || Object.keys(auc)[0];
const A = auc[realm];
const routes = JSON.parse(fs.readFileSync(path.join(__dirname, "routes.json"), "utf8"));

// ---------- parse Data_API.lua
const lua = fs.readFileSync(path.join(root, "data", "legacy", "Data_API.lua"), "utf8");
const items = {}, recipes = [];
for (const m of lua.matchAll(/\[(\d+)\]=\{name="((?:[^"\\]|\\.)*)",sell=(\d+),buy=(\d+)/g))
  items[m[1]] = { name: m[2].replace(/\\"/g, '"'), sell: +m[3], buy: +m[4] };
for (const m of lua.matchAll(/\{id=(\d+),name="((?:[^"\\]|\\.)*)",prof="([^"]*)",cat="(?:[^"\\]|\\.)*",(?:out=(\d+),outQty=([\d.]+),)?mats=\{(.*?)\}\},/g)) {
  const mats = [...m[6].matchAll(/\{(\d+),(\d+)\}/g)].map(x => [x[1], +x[2]]);
  recipes.push({ id: +m[1], name: m[2].replace(/\\"/g, '"'), prof: m[3], out: m[4], outQty: m[5] ? +m[5] : 1, mats });
}
const nameOf = id => (items[id] && items[id].name) || "item:" + id;

// Reagents sold by vendors in unlimited supply (classic-era trade-supply goods).
const VENDOR = new Set(["Coarse Thread", "Fine Thread", "Silken Thread", "Heavy Silken Thread", "Rune Thread",
  "Empty Vial", "Leaded Vial", "Crystal Vial", "Imbued Vial", "Salt", "Weak Flux", "Strong Flux", "Bleach",
  "Gray Dye", "Red Dye", "Blue Dye", "Green Dye", "Pink Dye", "Purple Dye", "Orange Dye", "Yellow Dye", "Black Dye",
  "Copper Rod", "Simple Wood", "Blank Parchment", "Refreshing Spring Water", "Mote of Magic",
  "Spool of Light Chartreuse Silk Thread", "Thick Spider's Silk", "Coal", "Flask of Mojo"]);

const TODAY = Math.floor((Date.now() / 1000 - 1577836800) / 86400);   // Auctionator day index
function ahPrice(id) {
  const e = A[id];
  if (!e || !e.m) return null;
  const days = Object.keys(e.h || {}).concat(Object.keys(e.l || {})).map(Number);
  const last = days.length ? Math.max(...days) : null;
  return { unit: e.m, avail: last != null && e.a ? (e.a[last] || 0) : null, age: last != null ? TODAY - last : null };
}

const memo = {};
function unitCost(id, prof, depth = 0) {   // cheapest way to obtain 1 unit
  const key = id + "|" + prof;
  if (memo[key] && depth === 0) return memo[key];
  const it = items[id] || {};
  const opts = [];
  const ah = ahPrice(id);
  if (ah) opts.push({ unit: ah.unit, src: "AH", ah });
  if (VENDOR.has(it.name) && it.buy > 0) opts.push({ unit: it.buy, src: "vendor" });
  if (depth < 2) {
    const r = recipes.find(r => r.out === String(id) && r.prof === prof);
    if (r) {
      let c = 0, ok = true;
      for (const [mid, q] of r.mats) { const u = unitCost(mid, prof, depth + 1); if (!u) { ok = false; break; } c += u.unit * q; }
      if (ok) opts.push({ unit: Math.ceil(c / (r.outQty || 1)), src: "craft" });
    }
  }
  opts.sort((a, b) => a.unit - b.unit);
  const best = opts[0] || null;
  if (best && depth === 0) memo[key] = best;
  return best;
}

function gold(c) {
  if (c == null) return "?";
  const g = Math.floor(c / 10000), s = Math.floor((c % 10000) / 100), cc = Math.round(c % 100);
  return (g ? g + "g " : "") + (g || s ? s + "s " : "") + cc + "c";
}

let patternPrices = {};
try { patternPrices = JSON.parse(fs.readFileSync(path.join(__dirname, "pattern_prices.json"), "utf8").replace(/^﻿/, "")); } catch (e) {}

// Materials cost of all steps starting below `cap` (intermediates netted out).
function ledgerCost(prof, steps, cap) {
  const consumed = {}, produced = {};
  let patterns = 0;
  const seenPat = new Set();
  for (const [from, , rname, crafts, src] of steps) {
    if (from >= cap) continue;
    const cands = recipes.filter(r => r.name.toLowerCase() === rname.toLowerCase());
    const r = cands.find(r => r.prof === prof) || cands[0];
    if (!r) continue;
    if (src === "vendor" && !seenPat.has(rname)) { seenPat.add(rname); patterns += (patternPrices[rname] || {}).buy || 0; }
    for (const [id, q] of r.mats) consumed[id] = (consumed[id] || 0) + q * crafts;
    if (r.out) produced[r.out] = (produced[r.out] || 0) + r.outQty * crafts;
  }
  let mats = 0;
  for (const id of Object.keys(consumed)) {
    const need = Math.ceil(consumed[id] - (produced[id] || 0));
    if (need <= 0) continue;
    const u = unitCost(id, prof);
    if (u) mats += u.unit * need;
  }
  return { mats, patterns };
}

const md = [];
const summary = [];
md.push(`# Cost to level crafting professions 1-300 (realm: ${realm})`);
md.push(`Prices: Auctionator lowest listing, latest scan. Reagents: Blizzard Game Data API (Forever). Routes: Wowhead Forever guides.\n`);
for (const [prof, steps] of Object.entries(routes)) {
  if (prof.startsWith("_")) continue;
  const seg = [150, 225, 301].map(cap => ledgerCost(prof, steps, cap));
  const consumed = {}, produced = {}, unmatched = [], patterns = [];
  for (const [, , rname, crafts, from] of steps) {
    const cands = recipes.filter(r => r.name.toLowerCase() === rname.toLowerCase());
    const r = cands.find(r => r.prof === prof) || cands[0];
    if (!r) { unmatched.push(rname); continue; }
    if (from === "vendor" && !patterns.includes(rname)) patterns.push(rname);
    for (const [id, q] of r.mats) consumed[id] = (consumed[id] || 0) + q * crafts;
    if (r.out) produced[r.out] = (produced[r.out] || 0) + r.outQty * crafts;
  }
  const lines = [];
  let total = 0, unknown = [], short = [];
  for (const id of Object.keys(consumed)) {
    const need = Math.ceil(consumed[id] - (produced[id] || 0));
    if (need <= 0) continue;
    const u = unitCost(id, prof);
    if (!u) { unknown.push(`${need}x ${nameOf(id)}`); continue; }
    const cost = u.unit * need;
    total += cost;
    let flag = "";
    if (u.src === "AH" && u.ah.avail != null && u.ah.avail < need) { flag = `only ${u.ah.avail} listed`; short.push(nameOf(id)); }
    if (u.src === "AH" && u.ah.age > 3) flag += (flag ? ", " : "") + `price ${u.ah.age}d old`;
    lines.push({ name: nameOf(id), need, unit: u.unit, cost, src: u.src, flag });
  }
  // leftovers you can vendor back (outputs not consumed later)
  let resale = 0;
  for (const id of Object.keys(produced)) {
    const left = Math.floor(produced[id] - (consumed[id] || 0));
    if (left > 0 && items[id]) resale += left * items[id].sell;
  }
  lines.sort((a, b) => b.cost - a.cost);
  const t = s => s.mats + s.patterns;
  summary.push({ prof, total, resale, unknown, short, unmatched, patterns,
    to150: t(seg[0]), to225: t(seg[1]) - t(seg[0]), to300: t(seg[2]) - t(seg[1]), patternCost: seg[2].patterns });
  md.push(`## ${prof}: ${gold(total + seg[2].patterns)} total (materials ${gold(total)} + vendor recipes ${gold(seg[2].patterns)})`);
  md.push(`1→150: ${gold(t(seg[0]))} · 150→225: ${gold(t(seg[1]) - t(seg[0]))} · 225→300: ${gold(t(seg[2]) - t(seg[1]))} · vendor-back of crafted items ≈ ${gold(resale)}\n`);
  md.push(`| Material | Qty | Each | Total | From | Note |\n|---|---:|---:|---:|---|---|`);
  for (const l of lines) md.push(`| ${l.name} | ${l.need} | ${gold(l.unit)} | ${gold(l.cost)} | ${l.src} | ${l.flag} |`);
  if (unknown.length) md.push(`\n**No price found (not on AH in your data):** ${unknown.join(", ")}`);
  if (unmatched.length) md.push(`\n**Route step not found in Forever recipe data:** ${unmatched.join(", ")}`);
  if (patterns.length) md.push(`\n**Recipes to buy from vendors (cost not included):** ${patterns.join(", ")}`);
  md.push("");
}
const out = process.argv[4];
if (out) fs.writeFileSync(out, md.join("\n"));
console.log("Profession      to 150        150-225       225-300       TOTAL         (recipes incl.)  vendor-back");
for (const s of summary) {
  console.log(`${s.prof.padEnd(15)} ${gold(s.to150).padEnd(13)} ${gold(s.to225).padEnd(13)} ${gold(s.to300).padEnd(13)} ${gold(s.to150 + s.to225 + s.to300).padEnd(13)} (${gold(s.patternCost)})  ~${gold(s.resale)}` +
    (s.short.length ? `  | thin AH: ${s.short.join(", ")}` : "") +
    (s.unknown.length ? `  | NO PRICE: ${s.unknown.join(", ")}` : "") +
    (s.unmatched.length ? `  | UNMATCHED: ${s.unmatched.join(", ")}` : ""));
}
