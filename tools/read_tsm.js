// CLI: node tools/read_tsm.js <TradeSkillMaster_AppHelper/AppData.lua> [out.json]
const fs = require("fs");
const json = JSON.stringify(require("./tsm_decode.js").read(process.argv[2]));
if (process.argv[3]) fs.writeFileSync(process.argv[3], json); else process.stdout.write(json);
