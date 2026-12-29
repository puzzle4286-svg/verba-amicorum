// Sends a letter the way the website does. Used by the end-to-end test.
//   node tools/send-letter.mjs <server> <code> <message> [name] [fakeClientIp]
// Only works against a local `wrangler dev` started with Cloudflare's always-pass Turnstile test
// keys (server/.dev.vars.example). fakeClientIp sets CF-Connecting-IP, which the real edge overwrites.
import { encryptLetter } from "../server/test/crypto-reference.js";

const [server, id, message, name = "", ip] = process.argv.slice(2);
const headers = { "content-type": "application/json", ...(ip ? { "cf-connecting-ip": ip } : {}) };

const infoRes = await fetch(`${server}/api/m/${id}`, { headers });
const info = await infoRes.json();
if (!infoRes.ok) {
  console.log(infoRes.status, JSON.stringify(info));
  process.exit(1);
}
const body = { ...(await encryptLetter(info.publicKey, message, name)), captcha: "XXXX.DUMMY.TOKEN.XXXX" };
const res = await fetch(`${server}/api/m/${id}/letters`, { method: "POST", headers, body: JSON.stringify(body) });
console.log(res.status, JSON.stringify(await res.json()));
process.exit(res.status === 201 ? 0 : 1);
