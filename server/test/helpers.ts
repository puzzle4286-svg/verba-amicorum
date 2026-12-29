import { SELF } from "cloudflare:test";
import { b64urlDecode, b64urlEncode } from "../public/crypto.js";

export const api = (path: string, init: RequestInit & { token?: string; tz?: number } = {}) => {
  const headers = new Headers(init.headers);
  if (init.token) headers.set("authorization", `Bearer ${init.token}`);
  if (init.tz !== undefined) headers.set("x-tz-offset", String(init.tz));
  return SELF.fetch(`https://postbox.test${path}`, { ...init, headers });
};

export const post = (path: string, body: unknown, extra: { token?: string; tz?: number } = {}) =>
  api(path, { method: "POST", body: JSON.stringify(body), ...extra });

/** A recipient keypair, like the app would hold. */
export async function newRecipient() {
  const kp = (await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"])) as CryptoKeyPair;
  const pub = new Uint8Array((await crypto.subtle.exportKey("raw", kp.publicKey)) as ArrayBuffer);
  return { privateKey: kp.privateKey, publicKey: b64urlEncode(pub) };
}

export async function registerMailbox(tz = 0, publicKey?: string) {
  const pk = publicKey ?? (await newRecipient()).publicKey;
  const r = await post("/api/mailboxes", { publicKey: pk, tzOffset: tz });
  const body = (await r.json()) as { id: string; token: string };
  return { ...body, publicKey: pk };
}

/** Independent decrypt implementation (mirrors what the Flutter app does). */
export async function decryptLetter(
  recipient: { privateKey: CryptoKey; publicKey: string },
  l: { epk: string; n: string; ct: string },
) {
  const epk = b64urlDecode(l.epk);
  const rpk = b64urlDecode(recipient.publicKey);
  const epkKey = await crypto.subtle.importKey("raw", epk, { name: "X25519" }, false, []);
  const shared = await crypto.subtle.deriveBits(({ name: "X25519", public: epkKey } as any), recipient.privateKey, 256);
  const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
  const key = await crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: new Uint8Array([...epk, ...rpk]), info: new TextEncoder().encode("postbox-v1") },
    hkdf,
    { name: "AES-GCM", length: 256 },
    false,
    ["decrypt"],
  );
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: b64urlDecode(l.n) }, key, b64urlDecode(l.ct));
  return JSON.parse(new TextDecoder().decode(plain)) as { m: string; n: string };
}
