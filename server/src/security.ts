import { Env, HttpError, b64url, intVar, randomBytes, sha256Hex } from "./util";

export const HOUR = 3_600_000;

/**
 * Every POST must be JSON from our own origin. A browser on another site can't
 * send `application/json` cross-origin without a CORS preflight (which we never
 * grant), and its `Origin` header gives it away anyway.
 */
export function checkPost(req: Request) {
  const origin = req.headers.get("origin");
  if (origin && origin !== new URL(req.url).origin) throw new HttpError(403, "bad_origin");
  if (!(req.headers.get("content-type") ?? "").toLowerCase().startsWith("application/json")) {
    throw new HttpError(415, "json_required");
  }
}

// ---- Client identity (hashed IP) ------------------------------------------

let saltCache: string | undefined;

async function salt(env: Env): Promise<string> {
  if (saltCache) return saltCache;
  const read = () => env.DB.prepare("SELECT value FROM meta WHERE key = 'salt'").first<{ value: string }>();
  let row = await read();
  if (!row) {
    await env.DB.prepare("INSERT OR IGNORE INTO meta (key, value) VALUES ('salt', ?1)")
      .bind(b64url(randomBytes(16)))
      .run();
    row = await read();
  }
  return (saltCache = row!.value);
}

/** IPv6 users get a whole /64, so rotating the low bits doesn't dodge limits. */
export function normalizeIp(ip: string): string {
  if (!ip.includes(":") || ip.includes(".")) return ip;
  const [a, b] = ip.split("::");
  const head = a ? a.split(":") : [];
  const groups =
    b === undefined
      ? head
      : [...head, ...Array(Math.max(0, 8 - head.length - (b ? b.split(":").length : 0))).fill("0"), ...(b ? b.split(":") : [])];
  return groups
    .slice(0, 4)
    .map((g) => g.toLowerCase().replace(/^0+(?=.)/, ""))
    .join(":");
}

/** Stable pseudonym for the caller. Cloudflare sets CF-Connecting-IP; clients can't forge it. */
export async function clientKey(env: Env, req: Request): Promise<string> {
  const ip = normalizeIp(req.headers.get("cf-connecting-ip") ?? "unknown");
  return (await sha256Hex(`${await salt(env)}|${ip}`)).slice(0, 32);
}

// ---- Rate limiting ----------------------------------------------------------

/** Counts one event. Returns false once [who] has gone over [limit] in the current window. */
export async function hit(
  env: Env,
  scope: string,
  who: string,
  windowMs: number,
  limit: number,
  now: number,
): Promise<boolean> {
  const window = Math.floor(now / windowMs);
  const row = await env.DB.prepare(
    `INSERT INTO rate_limits (key, window, count, expires_at) VALUES (?1, ?2, 1, ?3)
     ON CONFLICT (key, window) DO UPDATE SET count = count + 1
     RETURNING count`,
  )
    .bind(`${scope}:${who}`, window, (window + 2) * windowMs)
    .first<{ count: number }>();
  return (row?.count ?? 1) <= limit;
}

/** Housekeeping: drop expired counters and challenges. */
export async function prune(env: Env, now: number) {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM rate_limits WHERE expires_at < ?1").bind(now),
    env.DB.prepare("DELETE FROM challenges WHERE expires_at < ?1").bind(now),
  ]);
}

// ---- Proof of work ------------------------------------------------------------
// The sending page must find `counter` such that SHA-256(`${salt}:${counter}`) starts with
// `bits` zero bits. Cheap for one letter, costly for a flood. Challenges are single use.

const CHALLENGE_TTL = 10 * 60_000;

export function leadingZeroBits(bytes: Uint8Array): number {
  let n = 0;
  for (const b of bytes) {
    if (b === 0) {
      n += 8;
      continue;
    }
    return n + Math.clz32(b) - 24;
  }
  return n;
}

export async function issueChallenge(env: Env, mailboxId: string, now: number) {
  const id = b64url(randomBytes(16));
  const salt = b64url(randomBytes(16));
  const bits = intVar(env.POW_BITS, 16, 0, 28);
  await env.DB.prepare(
    "INSERT INTO challenges (id, mailbox_id, salt, bits, expires_at) VALUES (?1, ?2, ?3, ?4, ?5)",
  )
    .bind(id, mailboxId, salt, bits, now + CHALLENGE_TTL)
    .run();
  return { id, salt, bits };
}

export async function verifyPow(env: Env, mailboxId: string, pow: unknown, now: number) {
  const p = pow as { id?: unknown; counter?: unknown } | null;
  if (!p || typeof p.id !== "string" || !Number.isSafeInteger(p.counter) || (p.counter as number) < 0) {
    throw new HttpError(400, "bad_pow");
  }
  // Consume first: one try per challenge.
  const row = await env.DB.prepare(
    "DELETE FROM challenges WHERE id = ?1 AND mailbox_id = ?2 AND expires_at > ?3 RETURNING salt, bits",
  )
    .bind(p.id, mailboxId, now)
    .first<{ salt: string; bits: number }>();
  if (!row) throw new HttpError(403, "bad_pow");
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${row.salt}:${p.counter}`)),
  );
  if (leadingZeroBits(digest) < row.bits) throw new HttpError(403, "bad_pow");
}
