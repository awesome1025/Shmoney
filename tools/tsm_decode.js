// Reads TSM's desktop-app data (TradeSkillMaster_AppHelper/AppData.lua) into JSON:
// { "<BLOCK>|<scope>": { downloadTime, fields, items: { itemString: [values...] } } }
// Values are TSM's base-32 integers (digits 0-9 then A-V); prices are copper.
// Usage: node tools/read_tsm.js "<path to AppData.lua>" [out.json]
const fs = require("fs");
function read(file) {
const txt = fs.readFileSync(file, "utf8");
const out = {};
for (const m of txt.matchAll(/LoadData\("([^"]+)","([^"]+)",\[\[return (\{[\s\S]*?\})\]\]\)/g)) {
  const [, block, scope, body] = m;
  if (block === "APP_INFO") continue;
  const dt = +(body.match(/downloadTime=(\d+)/) || [])[1];
  const fields = [...(body.match(/fields=\{([^}]*)\}/) || [, ""])[1].matchAll(/"([^"]+)"/g)].map(x => x[1]);
  const items = {};
  const data = body.slice(body.indexOf("data={") + 6);
  for (const row of data.matchAll(/\{("[^"]*"|[^,{}]+),([^{}]*)\}/g)) {
    const key = row[1].replace(/"/g, "");
    items[key] = row[2].split(",").map(v => (v === "" ? null : parseInt(v, 32)));
  }
  out[block + "|" + scope] = { downloadTime: dt, fields, items };
}
return out;
}
module.exports = { read };
if (require.main === module) {
  const json = JSON.stringify(read(process.argv[2]));
  if (process.argv[3]) fs.writeFileSync(process.argv[3], json); else process.stdout.write(json);
}
