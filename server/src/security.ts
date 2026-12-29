import { weekIndex } from "./time";
import { Env, HttpError, b64url, intVar, randomBytes, sha256Hex } from "./util";

export const HOUR = 3_600_000;

/** A mailbox nobody has opened the app for in this long is deleted. */
export const INACTIVE_DAYS = 183;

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

/** Housekeeping, run daily: forget anything that has served its purpose. */
export async function prune(env: Env, now: number) {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM rate_limits WHERE expires_at < ?1").bind(now),
    // Unused codes are deleted once they expire; used ones (just dates) after half a year.
    env.DB.prepare("DELETE FROM invites WHERE used_at IS NULL AND expires_at < ?1").bind(now),
    env.DB.prepare("DELETE FROM invites WHERE used_at < ?1").bind(now - 180 * 86_400_000),
    // A mailbox whose app has not checked in for 6 months is deleted, letters with it.
    env.DB.prepare("DELETE FROM mailboxes WHERE MAX(last_seen_at, created_at) < ?1").bind(now - INACTIVE_DAYS * 86_400_000),
  ]);
  // A letter is kept through the end of the week after the one it arrived in (7 to 14 days), so a device
  // that is opened once a week always catches every letter. Weeks are the owner's, so go by time zone.
  const zones = await env.DB.prepare("SELECT DISTINCT tz_offset FROM mailboxes").all<{ tz_offset: number }>();
  await env.DB.batch(
    zones.results.map((z) =>
      env.DB.prepare(
        "DELETE FROM letters WHERE week < ?1 AND mailbox_id IN (SELECT id FROM mailboxes WHERE tz_offset = ?2)",
      ).bind(weekIndex(now, z.tz_offset) - 1, z.tz_offset),
    ),
  );
}

// ---- Human check (Cloudflare Turnstile) -----------------------------------------

/** Throws unless [token] is a valid, unused Turnstile token for this site. Fails closed. */
export async function verifyTurnstile(env: Env, token: unknown, req: Request): Promise<void> {
  if (!env.TURNSTILE_SECRET) throw new HttpError(503, "captcha_not_configured");
  if (typeof token !== "string" || token.length < 8 || token.length > 2048) {
    throw new HttpError(403, "bad_captcha");
  }
  const form = new URLSearchParams({ secret: env.TURNSTILE_SECRET, response: token });
  const ip = req.headers.get("cf-connecting-ip");
  if (ip) form.set("remoteip", ip);
  let ok = false;
  try {
    const res = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      body: form,
    });
    ok = ((await res.json()) as { success?: boolean }).success === true;
  } catch {
    throw new HttpError(503, "captcha_unavailable");
  }
  if (!ok) throw new HttpError(403, "bad_captcha");
}
