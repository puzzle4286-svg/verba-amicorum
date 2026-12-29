// Letter encryption, shared by the website and the tests. Runs in any
// environment with WebCrypto (browsers, Node 20+, Workers).
//
// Scheme (see docs/PROTOCOL.md): ephemeral X25519 -> HKDF-SHA256 -> AES-256-GCM.
// Only the holder of the recipient's private key can decrypt.

export const MAX_MESSAGE = 150;
export const MAX_NAME = 15;
export const PLAINTEXT_BYTES = 1024; // letters are padded to this size
const INFO = new TextEncoder().encode("verba-v1");

export function b64urlEncode(bytes) {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function b64urlDecode(str) {
  const b64 = str.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (str.length % 4)) % 4);
  return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}

/** Length in characters (Unicode code points, so emoji count as one). */
export const charLength = (s) => [...s].length;

/** Remove control characters and cut to [max] characters. */
export function clean(s, max) {
  return [...s.replace(/[\u0000-\u001f\u007f]/g, " ").trim()].slice(0, max).join("");
}

/** Encrypt a letter for the recipient's public key (base64url, 32 bytes). */
export async function encryptLetter(recipientPublicKey, message, name = "") {
  const subtle = globalThis.crypto.subtle;
  const rpkBytes = b64urlDecode(recipientPublicKey);
  const rpk = await subtle.importKey("raw", rpkBytes, { name: "X25519" }, false, []);
  const eph = await subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]);
  const epkBytes = new Uint8Array(await subtle.exportKey("raw", eph.publicKey));
  const shared = await subtle.deriveBits({ name: "X25519", public: rpk }, eph.privateKey, 256);

  const salt = new Uint8Array([...epkBytes, ...rpkBytes]);
  const hkdf = await subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
  const key = await subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt, info: INFO },
    hkdf,
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt"],
  );

  const json = JSON.stringify({ m: clean(message, MAX_MESSAGE), n: clean(name, MAX_NAME) });
  const plain = new TextEncoder().encode(json);
  if (plain.length > PLAINTEXT_BYTES) throw new Error("letter too long");
  const padded = new Uint8Array(PLAINTEXT_BYTES).fill(0x20); // spaces; JSON ignores them
  padded.set(plain);

  const nonce = globalThis.crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await subtle.encrypt({ name: "AES-GCM", iv: nonce }, key, padded));
  return { v: 1, epk: b64urlEncode(epkBytes), n: b64urlEncode(nonce), ct: b64urlEncode(ct) };
}
