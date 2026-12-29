// Sends a letter the way the website does. Used by the end-to-end test.
//   node tools/send-letter.mjs <server> <mailboxId> <message> [name]
import { encryptLetter } from "../server/public/crypto.js";

const [server, id, message, name = ""] = process.argv.slice(2);
const info = await (await fetch(`${server}/api/m/${id}`)).json();
const body = await encryptLetter(info.publicKey, message, name);
const res = await fetch(`${server}/api/m/${id}/letters`, {
  method: "POST",
  headers: { "content-type": "application/json" },
  body: JSON.stringify(body),
});
console.log(res.status, JSON.stringify(await res.json()));
process.exit(res.status === 201 ? 0 : 1);
