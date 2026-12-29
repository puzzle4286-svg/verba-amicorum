// Sends a letter the way the website does. Used by the end-to-end test.
//   node tools/send-letter.mjs <server> <mailboxId> <message> [name] [fakeClientIp]
// fakeClientIp only works against a local `wrangler dev`: on Cloudflare the edge overwrites
// the CF-Connecting-IP header, so clients cannot choose their own address.
import { encryptLetter } from "../server/public/crypto.js";
import { solve } from "../server/public/pow.js";

const [server, id, message, name = "", ip] = process.argv.slice(2);
const headers = { "content-type": "application/json", ...(ip ? { "cf-connecting-ip": ip } : {}) };

const info = await (await fetch(`${server}/api/m/${id}`)).json();
const chRes = await fetch(`${server}/api/m/${id}/challenge`, { headers });
const ch = await chRes.json();
if (!chRes.ok) {
  console.log(chRes.status, JSON.stringify(ch));
  process.exit(1);
}
const pow = { id: ch.id, counter: await solve(ch.salt, ch.bits) };
const body = { ...(await encryptLetter(info.publicKey, message, name)), pow };
const res = await fetch(`${server}/api/m/${id}/letters`, { method: "POST", headers, body: JSON.stringify(body) });
console.log(res.status, JSON.stringify(await res.json()));
process.exit(res.status === 201 ? 0 : 1);
