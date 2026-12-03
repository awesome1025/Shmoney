// Thin CLI wrapper kept for old commands: node tools/read_auctionator.js <Auctionator.lua> [out.json]
const fs = require("fs");
const json = JSON.stringify(require("./auctionator_decode.js").read(process.argv[2]));
if (process.argv[3]) fs.writeFileSync(process.argv[3], json); else process.stdout.write(json);
