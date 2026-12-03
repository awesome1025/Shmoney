// For each profession and skill window, list every learnable recipe with its cost per craft
// at current AH prices - to spot cheaper alternatives to the guide's route steps.
//   learn skill/source : WhatsTraining's Forever (Camelot) recipe data (installed addon)
//   reagents           : data/legacy/Data_API.lua (Blizzard Game Data API)
//   prices             : Auctionator DB decoded by read_auctionator.js
// Usage: node tools/alternatives.js <auc.json> <realm> <Profession> <fromSkill> <toSkill>
const fs = require("fs"), path = require("path");
const [aucFile, realm, prof, lo, hi] = process.argv.slice(2);
const A = JSON.parse(fs.readFileSync(aucFile, "utf8"))[realm];
const root = path.resolve(__dirname, "..", "..");
const lua = fs.readFileSync(path.join(root, "data", "legacy", "Data_API.lua"), "utf8");
const items = {}, byOut = {};
for (const m of lua.matchAll(/\[(\d+)\]=\{name="((?:[^"\\]|\\.)*)",sell=(\d+),buy=(\d+)/g)) items[m[1]] = { name: m[2], sell: +m[3], buy: +m[4] };
for (const m of lua.matchAll(/\{id=(\d+),name="((?:[^"\\]|\\.)*)",prof="([^"]*)",cat="(?:[^"\\]|\\.)*",(?:out=(\d+),outQty=([\d.]+),)?mats=\{(.*?)\}\},/g)) {
  if (m[3] !== prof || !m[4]) continue;
  byOut[m[4]] = byOut[m[4]] || { name: m[2], mats: [...m[6].matchAll(/\{(\d+),(\d+)\}/g)].map(x => [x[1], +x[2]]) };
}
const wtFile = `E:/World of Warcraft/_forever_/Interface/AddOns/WhatsTraining/Crafting/Recipes/Camelot/${prof.replace(" ", "")}.lua`;
const wt = fs.readFileSync(wtFile, "utf8");
const VENDOR = new Set(["Coarse Thread", "Fine Thread", "Silken Thread", "Heavy Silken Thread", "Rune Thread", "Empty Vial",
  "Leaded Vial", "Crystal Vial", "Imbued Vial", "Salt", "Weak Flux", "Strong Flux", "Bleach", "Gray Dye", "Red Dye", "Blue Dye",
  "Green Dye", "Pink Dye", "Purple Dye", "Orange Dye", "Yellow Dye", "Black Dye", "Copper Rod", "Simple Wood", "Blank Parchment",
  "Refreshing Spring Water", "Mote of Magic", "Coal", "Flask of Mojo"]);
const price = id => {
  const it = items[id] || {};
  const ah = A[id] && A[id].m;
  const v = VENDOR.has(it.name) && it.buy > 0 ? it.buy : null;
  return ah && v ? Math.min(ah, v) : (ah || v);
};
const g = c => c == null ? "?" : (c >= 10000 ? (c / 10000).toFixed(2) + "g" : (c / 100).toFixed(1) + "s");
const rows = [];
for (const m of wt.matchAll(/\{ spell = (\d+), skill = (\d+), creates = (\d+)([^\r\n]*)/g)) {
  const skill = +m[2]; if (skill < +lo || skill > +hi) continue;
  const r = byOut[m[3]]; if (!r) continue;
  const src = (m[4].match(/source = \{ ([^}]*) \}/) || [])[1] || "";
  const bound = /bound = true/.test(m[4]);
  let cost = 0, missing = [];
  for (const [id, q] of r.mats) { const p = price(id); if (p == null) missing.push((items[id] || {}).name || id); else cost += p * q; }
  const sell = (items[m[3]] || {}).sell || 0;
  rows.push({ skill, name: r.name, src: src.replace(/"/g, ""), bound, cost: missing.length ? null : cost, sell, missing,
    mats: r.mats.map(([id, q]) => q + "x " + ((items[id] || {}).name || id)).join(", ") });
}
rows.sort((a, b) => a.skill - b.skill || (a.cost ?? 1e12) - (b.cost ?? 1e12));
for (const r of rows)
  console.log(`${String(r.skill).padStart(3)}  ${r.name.padEnd(34)} ${g(r.cost).padStart(8)}/craft  vendor ${g(r.sell).padStart(7)}  [${r.src}${r.bound ? ", BoP" : ""}]  ${r.missing.length ? "NO PRICE: " + r.missing.join(", ") : r.mats}`);
