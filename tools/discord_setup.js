// One-time setup for the ShmoneyWoWAddon Discord (kept small on purpose): roles, channels, permissions, Community mode,
// AutoMod, the rules and download posts, and a never-expiring invite. Safe to run again: anything
// that already exists (matched by name) is left alone. Nothing is deleted.
//
//   1. Put the bot token in secret/discord_token.txt (secret/ is never committed).
//   2. node tools/discord_setup.js <server id> [--dry]
//
// --dry prints what it would do without changing anything.
"use strict";
const fs = require("fs");
const path = require("path");

const GUILD = process.argv[2];
const DRY = process.argv.includes("--dry");
if (!/^\d{15,22}$/.test(GUILD || "")) { console.error("usage: node tools/discord_setup.js <server id> [--dry]"); process.exit(1); }
const TOKEN = (process.env.DISCORD_TOKEN || fs.readFileSync(path.join(__dirname, "..", "secret", "discord_token.txt"), "utf8")).trim();
const API = "https://discord.com/api/v10";

async function api(method, route, body) {
  for (let attempt = 0; attempt < 5; attempt++) {
    const res = await fetch(API + route, {
      method, headers: { Authorization: "Bot " + TOKEN, "Content-Type": "application/json", "User-Agent": "DiscordBot (setup-script, 1.0)" },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (res.status === 429) { const j = await res.json(); await new Promise(r => setTimeout(r, (j.retry_after || 1) * 1000 + 100)); continue; }
    const text = await res.text();
    if (!res.ok) throw new Error(`${method} ${route} -> ${res.status} ${text}`);
    return text ? JSON.parse(text) : null;
  }
  throw new Error("rate limited too many times: " + route);
}
const change = async (what, method, route, body) => {
  console.log((DRY ? "[dry] " : "") + what);
  return DRY ? { id: "dry-" + what } : api(method, route, body);
};

// permission bits
const SEND = 1n << 11n, SEND_IN_THREADS = 1n << 38n, CREATE_PUBLIC_THREADS = 1n << 35n, CREATE_PRIVATE_THREADS = 1n << 36n, ADD_REACTIONS = 1n << 6n;
const readOnly = id => [{ id, type: 0, deny: String(SEND | SEND_IN_THREADS | CREATE_PUBLIC_THREADS | CREATE_PRIVATE_THREADS), allow: String(ADD_REACTIONS) }];

const RULES = [
  "**Rules**",
  "1. Be cool. No harassment or slurs.",
  "2. No gold selling, boosting ads, or RMT. Instant ban.",
  "3. Bugs and questions go in #shmoney-help with your `/shmoney debug` output and a screenshot.",
  "4. Export codes go in #export-codes. They contain no character or account names. If Discord turns a long code into a file, that's fine.",
  "5. Don't post other people's paid guides or private addons.",
  "6. No exploits, botting, or methods that get people banned. If you're not sure, ask first.",
].join("\n");
const DOWNLOAD = [
  "**Shmoney**: farm finder and gold/hour tracker for WoW Forever.",
  "",
  "Download: CurseForge link coming soon",
  "Source: <https://github.com/awesome1025/Shmoney>",
  "",
  "Install: unzip into `World of Warcraft\\_forever_\\Interface\\AddOns\\` so you have `AddOns\\Shmoney\\Shmoney.toc`.",
  "In game: `/shmoney`",
  "English game clients only for now.",
].join("\n");

(async () => {
  const guild = await api("GET", `/guilds/${GUILD}`);
  console.log(`server: ${guild.name}`);
  let channels = await api("GET", `/guilds/${GUILD}/channels`);
  let roles = await api("GET", `/guilds/${GUILD}/roles`);
  const everyone = GUILD; // @everyone has the server's id

  // roles
  for (const [name, color] of [["Dev", 0xf5c542], ["Tester", 0x4aa3df]]) {
    if (!roles.find(r => r.name === name)) await change(`role ${name}`, "POST", `/guilds/${GUILD}/roles`, { name, color, hoist: true, mentionable: false });
  }

  // categories and channels. type: 0 text, 4 category, 5 announcement (needs Community), 15 forum
  const byName = (name, type) => channels.find(c => c.name === name && (type == null || c.type === type));
  async function ensure(name, type, parent, extra = {}) {
    const have = byName(name);
    if (have) {
      if (parent && have.parent_id !== parent && !DRY) await api("PATCH", `/channels/${have.id}`, { parent_id: parent });
      return have;
    }
    const c = await change(`channel #${name}`, "POST", `/guilds/${GUILD}/channels`, { name, type, parent_id: parent || undefined, ...extra });
    channels.push({ ...c, name, type, parent_id: parent });
    return c;
  }
  const INFO = await ensure("INFO", 4, null, { position: 0 });
  const SHM = await ensure("SHMONEY ADDON", 4, null, { position: 1 });
  const FARM = await ensure("GOLD MAKING", 4, null, { position: 2 });

  const rules = await ensure("rules", 0, INFO.id, { permission_overwrites: readOnly(everyone), topic: "Read this first." });
  const modUpdates = await ensure("mod-updates", 0, INFO.id, {
    topic: "Discord's notices for server admins.",
    permission_overwrites: [{ id: everyone, type: 0, deny: String(1n << 10n) }], // hidden from members
  });

  // Community mode: needed for announcement channels, the welcome screen and server discovery later
  if (!guild.features.includes("COMMUNITY")) {
    await change("turn on Community (verification Medium, scan all media)", "PATCH", `/guilds/${GUILD}`, {
      features: [...guild.features, "COMMUNITY"], verification_level: 2, explicit_content_filter: 2,
      rules_channel_id: rules.id, public_updates_channel_id: modUpdates.id,
    });
  }
  const community = DRY || guild.features.includes("COMMUNITY") || true;

  await ensure("announcements", community ? 5 : 0, INFO.id, { permission_overwrites: readOnly(everyone), topic: "Shmoney releases and news." });
  const download = await ensure("addon-download", 0, INFO.id, { permission_overwrites: readOnly(everyone), topic: "Where to get Shmoney and how to install it." });

  await ensure("shmoney-help", 0, SHM.id, { topic: "Bugs, questions and ideas for Shmoney. For bugs, include /shmoney debug output and a screenshot." });
  await ensure("export-codes", 0, SHM.id, { topic: "Paste /shmoney export here. No names are in the codes." });

  await ensure("guides", 15, FARM.id, { topic: "One method per post: what you do, what you need, and what it makes.",
    available_tags: ["Mob farm", "Herbs/Ore", "Fishing", "Dungeon", "Crafting", "Auction House", "Leveling gold", "Max level"].map(name => ({ name })) });
  await ensure("farm-reports", 0, FARM.id, { topic: "Where you farmed, for how long, and what you made per hour." });
  const general = byName("general", 0);
  if (general) { if (general.parent_id !== FARM.id && !DRY) await api("PATCH", `/channels/${general.id}`, { parent_id: FARM.id }); }
  else await ensure("general", 0, FARM.id);

  // posts (only into empty channels)
  for (const [ch, text] of [[rules, RULES], [download, DOWNLOAD]]) {
    if (DRY || String(ch.id).startsWith("dry")) { console.log(`[dry] post in #${ch.name}`); continue; }
    const msgs = await api("GET", `/channels/${ch.id}/messages?limit=1`);
    if (!msgs.length) await change(`post in #${ch.name}`, "POST", `/channels/${ch.id}/messages`, { content: text });
  }

  // AutoMod: spam and mass mentions
  const rulesNow = DRY ? [] : await api("GET", `/guilds/${GUILD}/auto-moderation/rules`);
  if (!rulesNow.find(r => r.trigger_type === 3))
    await change("AutoMod: block spam", "POST", `/guilds/${GUILD}/auto-moderation/rules`, { name: "Block spam", event_type: 1, trigger_type: 3, actions: [{ type: 1 }], enabled: true });
  if (!rulesNow.find(r => r.trigger_type === 5))
    await change("AutoMod: block mention spam", "POST", `/guilds/${GUILD}/auto-moderation/rules`, { name: "Block mention spam", event_type: 1, trigger_type: 5, trigger_metadata: { mention_total_limit: 5 }, actions: [{ type: 1 }], enabled: true });

  // a permanent invite to #download
  if (!DRY) {
    const inv = await api("POST", `/channels/${download.id}/invites`, { max_age: 0, max_uses: 0, unique: false });
    console.log(`\ninvite: https://discord.gg/${inv.code}`);
  }
  console.log("\ndone. Give yourself the Dev role in Discord, and remove the bot from the server if you don't need it any more.");
})().catch(e => { console.error(e.message); process.exit(1); });
