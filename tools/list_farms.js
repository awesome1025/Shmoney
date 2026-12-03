// Prints the generated farm list (Shmoney/Data_Farms.lua) as Markdown, grouped by type.
// Usage: node tools/list_farms.js [out.md]
const fs = require("fs"), path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "Shmoney", "Data_Farms.lua"), "utf8");
const g = c => (c / 1e4).toFixed(1) + "g";
const farms = src.split("\n").filter(l => l.startsWith("  {id=")).map(l => {
  const s = k => (l.match(new RegExp(k + '="([^"]*)"')) || [])[1];
  const n = k => { const m = l.match(new RegExp("[,{]" + k + "=(-?[0-9.]+)")); return m ? +m[1] : null; };
  const mobs = (l.match(/mobs=\{([^}]*)\}/) || [, ""])[1].match(/"([^"]*)"/g) || [];
  return { id: s("id"), type: s("type"), name: s("name"), zone: s("zone"), x: n("x"), y: n("y"), lmin: n("lvlMin"), lmax: n("lvlMax"),
    skill: n("skillReq"), per: n("perHour"), unit: s("unit"), gph: n("predGPH"), run: n("predPerRun"), kpr: n("killsPerRun"),
    mobs: mobs.map(m => m.slice(1, -1)), skin: /skinning=true/.test(l),
    classes: ((l.match(/classes={([^}]*)}/) || [, ""])[1].match(/"([^"]*)"/g) || []).map(c => c.slice(1, -1)) };
});
const out = [];
const sec = (title, type, head, row) => {
  const list = farms.filter(f => f.type === type);
  out.push(`\n## ${title} (${list.length})\n`, head, head.replace(/[^|]+/g, "---"));
  list.forEach((f, i) => out.push(row(f, i + 1)));
};
sec("Mob grinds", "mob", "| # | g/h | Kills/h | Zone (x,y) | Lvl | Mobs |", (f, i) =>
  `| ${i} | ${g(f.gph)} | ${Math.round(f.per)} | ${f.zone} ${f.x},${f.y} | ${f.lmin}-${f.lmax} | ${f.mobs.slice(0, 3).join(", ")}${f.skin ? " (skin)" : ""} |`);
sec("Herb routes", "herb", "| # | g/h | Nodes/h | Zone | Skill | Main nodes |", (f, i) =>
  `| ${i} | ${g(f.gph)} | ${Math.round(f.per)} | ${f.zone} | ${f.skill} | ${f.mobs.slice(0, 4).join(", ")} |`);
sec("Ore routes", "ore", "| # | g/h | Nodes/h | Zone | Skill | Main nodes |", (f, i) =>
  `| ${i} | ${g(f.gph)} | ${Math.round(f.per)} | ${f.zone} | ${f.skill} | ${f.mobs.slice(0, 4).join(", ")} |`);
sec("Fishing", "fish", "| # | g/h | Catches/h | Spot |", (f, i) => `| ${i} | ${g(f.gph)} | ${Math.round(f.per)} | ${f.name} |`);
sec("Solo dungeon routes (max 5 runs/h on Forever)", "dungeon", "| # | g/h | Per run | Classes | Route |", (f, i) =>
  `| ${i} | ${f.gph ? g(f.gph) : "?"} | ${f.run ? g(f.run) : "?"} | ${f.classes.map(c => c[0] + c.slice(1).toLowerCase()).join(", ")} | ${f.name} |`);
const md = out.join("\n") + "\n";
if (process.argv[2]) fs.writeFileSync(process.argv[2], md); else process.stdout.write(md);
