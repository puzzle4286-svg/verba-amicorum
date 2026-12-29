// Admin tool: make one-time invite codes. Each code lets one person create one mailbox.
//   npm run invite                 # one code, valid 30 days, on the live database
//   npm run invite -- 5            # five codes
//   npm run invite -- 3 --days 7   # expire after 7 days
//   npm run invite -- --local      # on the local dev database
// The code is kept (readable, until it is used) so the admin page can list it; its hash is what the server checks.
import { createHash, randomInt } from "node:crypto";
import { execFileSync } from "node:child_process";

const args = process.argv.slice(2);
const local = args.includes("--local");
const dayIdx = args.indexOf("--days");
const days = dayIdx >= 0 ? Number(args[dayIdx + 1]) : 30;
const count = Number(args.find((a, i) => /^\d+$/.test(a) && i !== dayIdx + 1) ?? 1);
if (!Number.isInteger(count) || count < 1 || count > 100 || !Number.isFinite(days) || days < 1 || days > 365) {
  console.error("Usage: npm run invite -- [count 1-100] [--days 1-365] [--local]");
  process.exit(1);
}

// No I, L, O, 0, 1: easy to read out and type.
const ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
const makeCode = () =>
  Array.from({ length: 12 }, () => ALPHABET[randomInt(ALPHABET.length)])
    .join("")
    .replace(/(.{4})(?=.)/g, "$1-");
const hash = (code) => createHash("sha256").update(code.replace(/-/g, "")).digest("hex");

const codes = Array.from({ length: count }, makeCode);
const expires = Date.now() + days * 86_400_000;
const now = Date.now();
const sql = `INSERT INTO invites (code_hash, expires_at, code, created_at) VALUES ${codes
  .map((c) => `('${hash(c)}', ${expires}, '${c}', ${now})`)
  .join(", ")}`;

execFileSync("npx", ["wrangler", "d1", "execute", "verba-amicorum", local ? "--local" : "--remote", "--command", sql], {
  stdio: ["ignore", "ignore", "inherit"],
});

console.log(`\n${count === 1 ? "Invite code" : "Invite codes"} (one use each, valid ${days} days):\n`);
for (const c of codes) console.log(`  ${c}`);
console.log("\nGive it to the person. In the app they paste it on the first screen.\n");
