// Regenerates app/test/fixtures/vector.json: a letter encrypted by the website's
// code (server/test/crypto-reference.js) for a throwaway key, so the Dart app can prove
// it decrypts what the browser produces.
//   node tools/gen-test-vector.mjs
import { generateKeyPairSync } from "node:crypto";
import { writeFileSync } from "node:fs";
import { encryptLetter } from "../server/test/crypto-reference.js";

const kp = generateKeyPairSync("x25519");
const jwk = kp.privateKey.export({ format: "jwk" }); // d = private, x = public (base64url)
const message = "Hello from the browser ✉️";
const name = "Zoë";
const letter = await encryptLetter(jwk.x, message, name);

const out = new URL("../app/test/fixtures/vector.json", import.meta.url);
writeFileSync(out, JSON.stringify({ privateKey: jwk.d, publicKey: jwk.x, message, name, letter }, null, 2) + "\n");
console.log("wrote", out.pathname);
