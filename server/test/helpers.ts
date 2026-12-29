import { SELF } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { b64urlDecode, b64urlEncode, encryptLetter } from "./crypto-reference.js";
import { sha256Hex } from "../src/util";

let ipCounter = 0;
/** A fresh client address, so tests don't trip the per-client limits by accident. */
export const freshIp = () => `198.51.100.${(++ipCounter % 250) + 1}`;

export const api = (
  path: string,
  init: RequestInit & { token?: string; tz?: number; ip?: string } = {},
) => {
  const headers = new Headers(init.headers);
  if (init.token) headers.set("authorization", `Bearer ${init.token}`);
  if (init.tz !== undefined) headers.set("x-tz-offset", String(init.tz));
  headers.set("cf-connecting-ip", init.ip ?? freshIp());
  return SELF.fetch(`https://verba-amicorum.test${path}`, { ...init, headers });
};

export const post = (
  path: string,
  body: unknown,
  extra: { token?: string; tz?: number; ip?: string; headers?: Record<string, string> } = {},
) =>
  api(path, {
    method: "POST",
    body: JSON.stringify(body),
    ...extra,
    headers: { "content-type": "application/json", ...extra.headers },
  });

/** A recipient keypair, like the app would hold. */
export async function newRecipient() {
  const kp = (await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"])) as CryptoKeyPair;
  const pub = new Uint8Array((await crypto.subtle.exportKey("raw", kp.publicKey)) as ArrayBuffer);
  return { privateKey: kp.privateKey, publicKey: b64urlEncode(pub) };
}

/** The admin side: a one-time invite code, stored hashed like scripts/invite.mjs does. */
export async function makeInvite(code = "ABCD-EFGH-JKMN", expiresAt = Date.now() + 30 * 86_400_000) {
  const hash = await sha256Hex(code.replace(/-/g, ""));
  await ((env as any).DB as D1Database)
    .prepare("INSERT INTO invites (code_hash, expires_at, code, created_at) VALUES (?1, ?2, ?3, ?4)")
    .bind(hash, expiresAt, code, Date.now())
    .run();
  return code;
}

let inviteCounter = 0;
const freshCode = () => {
  const n = String(++inviteCounter).padStart(4, "0").replace(/0/g, "A").replace(/1/g, "B");
  return `AAAA-BBBB-${n}`;
};

export async function registerMailbox(tz = 0, publicKey?: string) {
  const pk = publicKey ?? (await newRecipient()).publicKey;
  const code = await makeInvite(freshCode());
  const r = await post("/api/mailboxes", { publicKey: pk, tzOffset: tz, inviteCode: code });
  const body = (await r.json()) as { id: string; token: string };
  return { ...body, publicKey: pk };
}

let tokenCounter = 0;

/** Does what the website does: pass the human check, encrypt, post. Returns the response. */
export async function sendLetter(
  mb: { id: string; publicKey: string },
  text = "hello",
  name = "Sam",
  ip: string = freshIp(),
  captcha = `good-token-${++tokenCounter}`,
) {
  const body = { ...(await encryptLetter(mb.publicKey, text, name)), captcha };
  return post(`/api/m/${mb.id}/letters`, body, { ip });
}

/** Independent decrypt implementation (mirrors what the Flutter app does). */
export async function decryptLetter(
  recipient: { privateKey: CryptoKey; publicKey: string },
  l: { epk: string; n: string; ct: string },
) {
  const epk = b64urlDecode(l.epk);
  const rpk = b64urlDecode(recipient.publicKey);
  const epkKey = await crypto.subtle.importKey("raw", epk, { name: "X25519" }, false, []);
  const shared = await crypto.subtle.deriveBits({ name: "X25519", public: epkKey } as any, recipient.privateKey, 256);
  const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
  const key = await crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: new Uint8Array([...epk, ...rpk]), info: new TextEncoder().encode("verba-v1") },
    hkdf,
    { name: "AES-GCM", length: 256 },
    false,
    ["decrypt"],
  );
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: b64urlDecode(l.n) }, key, b64urlDecode(l.ct));
  return JSON.parse(new TextDecoder().decode(plain)) as { m: string; n: string };
}

/** Empty every table so each test starts from nothing (storage is shared between tests). */
export async function resetDb() {
  const db = (env as any).DB as D1Database;
  await db.batch(
    ["letters", "mailboxes", "rate_limits", "invites"].map((t) => db.prepare(`DELETE FROM ${t}`)),
  );
}
