// Reads Auctionator's saved price database (CBOR inside a Lua SavedVariables string)
// and prints it as JSON: { realm: { dbKey: entry } }.
// Usage: node tools/read_auctionator.js "<path to Auctionator.lua>" [out.json]
const fs = require("fs");

function read(file) {
const buf = fs.readFileSync(file);

// --- locate AUCTIONATOR_PRICE_DATABASE = { ... } and parse ["key"] = "<lua string>" pairs
const start = buf.indexOf("AUCTIONATOR_PRICE_DATABASE = {");
if (start < 0) throw new Error("price database not found");

function parseLuaString(b, i) { // b[i] === '"'; returns [Buffer, nextIndex]
  const out = [];
  i++;
  while (i < b.length) {
    const c = b[i];
    if (c === 0x22) return [Buffer.from(out), i + 1];
    if (c === 0x5c) { // backslash
      const n = b[i + 1];
      if (n >= 0x30 && n <= 0x39) { // \ddd
        let j = i + 1, s = "";
        while (j < i + 4 && b[j] >= 0x30 && b[j] <= 0x39) { s += String.fromCharCode(b[j]); j++; }
        out.push(parseInt(s, 10)); i = j; continue;
      }
      const map = { 0x6e: 10, 0x72: 13, 0x74: 9, 0x61: 7, 0x62: 8, 0x66: 12, 0x76: 11, 0x5c: 92, 0x22: 34, 0x27: 39, 0x0a: 10 };
      out.push(map[n] !== undefined ? map[n] : n); i += 2; continue;
    }
    out.push(c); i++;
  }
  throw new Error("unterminated string");
}

// --- minimal CBOR decoder
function decodeCBOR(b) {
  let p = 0;
  const td = new TextDecoder();
  function len(ai) {
    if (ai < 24) return ai;
    if (ai === 24) return b[p++];
    if (ai === 25) { const v = b.readUInt16BE(p); p += 2; return v; }
    if (ai === 26) { const v = b.readUInt32BE(p); p += 4; return v; }
    if (ai === 27) { const v = Number(b.readBigUInt64BE(p)); p += 8; return v; }
    if (ai === 31) return -1;
    throw new Error("bad length " + ai);
  }
  function item() {
    const ib = b[p++], mt = ib >> 5, ai = ib & 31;
    if (mt === 0) return len(ai);
    if (mt === 1) return -1 - len(ai);
    if (mt === 2 || mt === 3) {
      const n = len(ai); const s = b.subarray(p, p + n); p += n;
      return mt === 3 ? td.decode(s) : s.toString("latin1");
    }
    if (mt === 4) {
      const n = len(ai), a = [];
      if (n < 0) { while (b[p] !== 0xff) a.push(item()); p++; } else for (let k = 0; k < n; k++) a.push(item());
      return a;
    }
    if (mt === 5) {
      const n = len(ai), o = {};
      if (n < 0) { while (b[p] !== 0xff) { const k = item(); o[k] = item(); } p++; }
      else for (let k = 0; k < n; k++) { const key = item(); o[key] = item(); }
      return o;
    }
    if (mt === 6) { len(ai); return item(); }
    if (mt === 7) {
      if (ai === 20) return false; if (ai === 21) return true; if (ai === 22 || ai === 23) return null;
      if (ai === 25) { const v = b.readUInt16BE(p); p += 2; return v; }
      if (ai === 26) { const v = b.readFloatBE(p); p += 4; return v; }
      if (ai === 27) { const v = b.readDoubleBE(p); p += 8; return v; }
    }
    throw new Error("unsupported CBOR " + ib.toString(16) + " at " + (p - 1));
  }
  return item();
}

const result = {};
let i = start;
const end = buf.indexOf("\nAUCTIONATOR_", start + 10);
while (i < end) {
  const k = buf.indexOf('["', i);
  if (k < 0 || k > end) break;
  const ke = buf.indexOf('"]', k);
  const key = buf.subarray(k + 2, ke).toString();
  let v = ke + 2;
  while (buf[v] === 0x20 || buf[v] === 0x3d) v++;
  if (buf[v] === 0x22) {
    const [raw, next] = parseLuaString(buf, v);
    try { result[key] = decodeCBOR(raw); } catch (e) { result[key] = { __error: e.message }; }
    i = next;
  } else if (buf[v] === 0x7b) {
    // Newer Auctionator: the realm is a Lua list of strings, each its own CBOR map; merge them.
    const merged = {}; let j = v + 1, bad = 0;
    for (;;) {
      while (buf[j] === 0x20 || buf[j] === 0x2c || buf[j] === 0x0a || buf[j] === 0x0d || buf[j] === 0x09) j++;
      if (buf[j] !== 0x22) break;
      const [raw, next] = parseLuaString(buf, j);
      try { Object.assign(merged, decodeCBOR(raw)); } catch (e) { bad++; }
      j = next;
    }
    result[key] = bad ? Object.assign(merged, { __errors: bad }) : merged;
    i = j;
  } else {
    i = buf.indexOf("\n", v);
  }
}
return result;
}
module.exports = { read };
if (require.main === module) {
  const json = JSON.stringify(read(process.argv[2]));
  if (process.argv[3]) fs.writeFileSync(process.argv[3], json); else process.stdout.write(json);
}
