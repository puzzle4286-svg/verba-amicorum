import { HOUR, checkPost, clientKey, hit, issueChallenge, prune, verifyPow } from "./security";
import { DAY, clampOffset, dayStartUtc, nextWeekStartUtc, weekIndex } from "./time";
import {
  Env,
  HttpError,
  b64url,
  intVar,
  json,
  randomBytes,
  readJson,
  sha256Hex,
} from "./util";

export type { Env };

// ---- Wire format (see docs/PROTOCOL.md) ----------------------------------
// Every letter is exactly this size, so the server learns nothing about length.
const PLAINTEXT_BYTES = 512;
const B64_RE = /^[A-Za-z0-9_-]+$/;
const LEN_PUBKEY = 43; // 32 bytes, base64url without padding
const LEN_NONCE = 16; // 12 bytes
const LEN_CT = Math.ceil(((PLAINTEXT_BYTES + 16) * 4) / 3); // 704
const ID_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";

function newId(): string {
  let id = "";
  for (const b of randomBytes(12)) id += ID_ALPHABET[b % ID_ALPHABET.length];
  return id;
}

interface Mailbox {
  id: string; // internal, never public
  link_id: string; // in the public link; the owner can replace it
  public_key: string;
  tz_offset: number;
  weekly_capacity: number;
  paused: number;
}

const MAILBOX_COLS = "id, link_id, public_key, tz_offset, weekly_capacity, paused";

// ---- Registration ----------------------------------------------------------

/** App install -> new mailbox. Returns the public link id and the secret token (once). */
async function createMailbox(req: Request, env: Env, now: number, ctx: ExecutionContext) {
  const body = await readJson(req);
  // Count every attempt, including wrong invite codes.
  if (!(await hit(env, "reg", await clientKey(env, req), DAY, 5, now))) {
    throw new HttpError(429, "rate_limited");
  }
  if (Math.random() < 0.05) ctx.waitUntil(prune(env, now));
  if (env.INVITE_CODE) {
    const given = await sha256Hex(String(body.inviteCode ?? ""));
    if (given !== (await sha256Hex(env.INVITE_CODE))) throw new HttpError(403, "bad_invite_code");
  }
  const publicKey = body.publicKey;
  if (typeof publicKey !== "string" || publicKey.length !== LEN_PUBKEY || !B64_RE.test(publicKey)) {
    throw new HttpError(400, "bad_public_key");
  }
  const id = newId();
  const linkId = newId();
  const token = b64url(randomBytes(32));
  const res = await env.DB.prepare(
    `INSERT INTO mailboxes (id, link_id, public_key, token_hash, tz_offset, weekly_capacity, created_at)
     SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7
     WHERE (SELECT COUNT(*) FROM mailboxes) < ?8`,
  )
    .bind(
      id,
      linkId,
      publicKey,
      await sha256Hex(token),
      clampOffset(body.tzOffset),
      intVar(env.WEEKLY_CAPACITY, 7, 1, 1000),
      now,
      intVar(env.MAX_MAILBOXES, 25),
    )
    .run();
  if (!res.meta.changes) throw new HttpError(403, "registrations_closed");
  return json({ id: linkId, token }, 201);
}

// ---- Public: the sending website -------------------------------------------

async function loadByLink(env: Env, linkId: string): Promise<Mailbox> {
  const row = await env.DB.prepare(`SELECT ${MAILBOX_COLS} FROM mailboxes WHERE link_id = ?1`)
    .bind(linkId)
    .first<Mailbox>();
  if (!row) throw new HttpError(404, "no_such_mailbox");
  return row;
}

async function weekCount(env: Env, mb: Mailbox, now: number): Promise<number> {
  const r = await env.DB.prepare("SELECT COUNT(*) AS n FROM letters WHERE mailbox_id = ?1 AND week = ?2")
    .bind(mb.id, weekIndex(now, mb.tz_offset))
    .first<{ n: number }>();
  return r?.n ?? 0;
}

const resetsAt = (mb: Mailbox, now: number) => new Date(nextWeekStartUtc(now, mb.tz_offset)).toISOString();

/** Throws unless the mailbox can take a letter right now. */
async function requireOpen(env: Env, mb: Mailbox, now: number) {
  if (mb.paused) throw new HttpError(423, "mailbox_paused");
  if ((await weekCount(env, mb, now)) >= mb.weekly_capacity) {
    throw new HttpError(409, "mailbox_full", { resetsAt: resetsAt(mb, now) });
  }
}

async function publicInfo(env: Env, linkId: string, now: number) {
  const mb = await loadByLink(env, linkId);
  const full = (await weekCount(env, mb, now)) >= mb.weekly_capacity;
  return json({
    publicKey: mb.public_key,
    paused: !!mb.paused,
    full,
    resetsAt: full ? resetsAt(mb, now) : null,
  });
}

async function getChallenge(req: Request, env: Env, linkId: string, now: number, ctx: ExecutionContext) {
  const mb = await loadByLink(env, linkId);
  await requireOpen(env, mb, now);
  if (!(await hit(env, "chal", await clientKey(env, req), HOUR, 30, now))) {
    throw new HttpError(429, "rate_limited");
  }
  if (Math.random() < 0.05) ctx.waitUntil(prune(env, now));
  return json(await issueChallenge(env, mb.id, now));
}

/** Drop an encrypted letter in. Atomic against the weekly cap. */
async function postLetter(req: Request, env: Env, linkId: string, now: number) {
  const { v, epk, n, ct, pow } = await readJson(req);
  const ok = (s: unknown, len: number) => typeof s === "string" && s.length === len && B64_RE.test(s);
  if (v !== 1 || !ok(epk, LEN_PUBKEY) || !ok(n, LEN_NONCE) || !ok(ct, LEN_CT)) {
    throw new HttpError(400, "bad_letter");
  }
  const mb = await loadByLink(env, linkId);
  await requireOpen(env, mb, now);

  // Per client: a couple of letters a day to this mailbox, a handful an hour overall.
  const who = await clientKey(env, req);
  const perMailbox = await hit(env, `l:${mb.id}`, who, DAY, intVar(env.PER_IP_DAILY, 2), now);
  const overall = await hit(env, "l", who, HOUR, 10, now);
  if (!perMailbox || !overall) throw new HttpError(429, "rate_limited");

  await verifyPow(env, mb.id, pow, now);

  const res = await env.DB.prepare(
    `INSERT INTO letters (mailbox_id, week, epk, nonce, ct, received_at)
     SELECT ?1, ?2, ?3, ?4, ?5, ?6
     WHERE (SELECT COUNT(*) FROM letters WHERE mailbox_id = ?1 AND week = ?2) < ?7`,
  )
    .bind(mb.id, weekIndex(now, mb.tz_offset), epk, n, ct, now, mb.weekly_capacity)
    .run();
  if (!res.meta.changes) throw new HttpError(409, "mailbox_full", { resetsAt: resetsAt(mb, now) });
  return json({ ok: true }, 201);
}

// ---- Owner: the app --------------------------------------------------------

/** `Authorization: Bearer <token>`, plus `X-Tz-Offset` (minutes east of UTC). */
async function authenticate(req: Request, env: Env): Promise<Mailbox> {
  const m = /^Bearer ([A-Za-z0-9_-]{20,64})$/.exec(req.headers.get("authorization") ?? "");
  if (!m) throw new HttpError(401, "unauthorized");
  const mb = await env.DB.prepare(`SELECT ${MAILBOX_COLS} FROM mailboxes WHERE token_hash = ?1`)
    .bind(await sha256Hex(m[1]))
    .first<Mailbox>();
  if (!mb) throw new HttpError(401, "unauthorized");
  const hdr = req.headers.get("x-tz-offset");
  if (hdr !== null) {
    const off = clampOffset(hdr);
    if (off !== mb.tz_offset) {
      await env.DB.prepare("UPDATE mailboxes SET tz_offset = ?1 WHERE id = ?2").bind(off, mb.id).run();
      mb.tz_offset = off;
    }
  }
  return mb;
}

const letterJson = (r: Record<string, unknown>) => ({
  id: r.id,
  epk: r.epk,
  n: r.nonce,
  ct: r.ct,
  receivedAt: r.received_at,
  openedAt: r.opened_at,
});

async function openedToday(env: Env, mb: Mailbox, now: number): Promise<boolean> {
  const r = await env.DB.prepare("SELECT 1 AS x FROM letters WHERE mailbox_id = ?1 AND opened_at >= ?2 LIMIT 1")
    .bind(mb.id, dayStartUtc(now, mb.tz_offset))
    .first();
  return !!r;
}

async function status(env: Env, mb: Mailbox, now: number) {
  const [pending, today, count] = await Promise.all([
    env.DB.prepare("SELECT COUNT(*) AS n FROM letters WHERE mailbox_id = ?1 AND opened_at IS NULL")
      .bind(mb.id)
      .first<{ n: number }>(),
    openedToday(env, mb, now),
    weekCount(env, mb, now),
  ]);
  return json({
    id: mb.link_id,
    paused: !!mb.paused,
    capacity: mb.weekly_capacity,
    weekCount: count,
    pending: pending?.n ?? 0,
    openedToday: today,
    nextOpenAt: today ? new Date(dayStartUtc(now, mb.tz_offset) + DAY).toISOString() : null,
  });
}

/** Open the oldest unopened letter, at most one per local day. Atomic. */
async function openNext(env: Env, mb: Mailbox, now: number) {
  const dayStart = dayStartUtc(now, mb.tz_offset);
  const res = await env.DB.prepare(
    `UPDATE letters SET opened_at = ?2
     WHERE id = (SELECT id FROM letters WHERE mailbox_id = ?1 AND opened_at IS NULL ORDER BY id LIMIT 1)
       AND NOT EXISTS (SELECT 1 FROM letters WHERE mailbox_id = ?1 AND opened_at >= ?3)
     RETURNING id, epk, nonce, ct, received_at, opened_at`,
  )
    .bind(mb.id, now, dayStart)
    .all();
  const row = res.results[0];
  if (row) return json({ letter: letterJson(row) });
  if (await openedToday(env, mb, now)) {
    throw new HttpError(429, "already_opened_today", {
      nextOpenAt: new Date(dayStart + DAY).toISOString(),
    });
  }
  throw new HttpError(404, "nothing_waiting");
}

async function listOpened(env: Env, mb: Mailbox) {
  const res = await env.DB.prepare(
    `SELECT id, epk, nonce, ct, received_at, opened_at FROM letters
     WHERE mailbox_id = ?1 AND opened_at IS NOT NULL ORDER BY opened_at DESC, id DESC LIMIT 500`,
  )
    .bind(mb.id)
    .all();
  return json({ letters: res.results.map(letterJson) });
}

/** Stop (or resume) accepting letters. */
async function setPaused(req: Request, env: Env, mb: Mailbox, now: number) {
  const { paused } = await readJson(req);
  if (typeof paused !== "boolean") throw new HttpError(400, "bad_request");
  await env.DB.prepare("UPDATE mailboxes SET paused = ?1 WHERE id = ?2").bind(paused ? 1 : 0, mb.id).run();
  return status(env, { ...mb, paused: paused ? 1 : 0 }, now);
}

/** New public link; the old one stops working at once. Letters are kept. */
async function rotateLink(env: Env, mb: Mailbox) {
  const linkId = newId();
  await env.DB.prepare("UPDATE mailboxes SET link_id = ?1 WHERE id = ?2").bind(linkId, mb.id).run();
  return json({ id: linkId });
}

// ---- Router --------------------------------------------------------------

async function route(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const now = Date.now();
  const { pathname } = new URL(req.url);
  const method = req.method;
  if (method === "POST") checkPost(req);
  let m: RegExpExecArray | null;

  if (pathname === "/api/mailboxes" && method === "POST") return createMailbox(req, env, now, ctx);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})$/.exec(pathname)) && method === "GET") return publicInfo(env, m[1], now);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})\/challenge$/.exec(pathname)) && method === "GET") {
    return getChallenge(req, env, m[1], now, ctx);
  }
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})\/letters$/.exec(pathname)) && method === "POST") {
    return postLetter(req, env, m[1], now);
  }
  if (pathname === "/api/me" && method === "GET") return status(env, await authenticate(req, env), now);
  if (pathname === "/api/me/open" && method === "POST") return openNext(env, await authenticate(req, env), now);
  if (pathname === "/api/me/letters" && method === "GET") return listOpened(env, await authenticate(req, env));
  if (pathname === "/api/me/pause" && method === "POST") return setPaused(req, env, await authenticate(req, env), now);
  if (pathname === "/api/me/rotate-link" && method === "POST") return rotateLink(env, await authenticate(req, env));
  throw new HttpError(404, "not_found");
}

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    if (!new URL(req.url).pathname.startsWith("/api/")) return env.ASSETS.fetch(req);
    try {
      return await route(req, env, ctx);
    } catch (e) {
      if (e instanceof HttpError) {
        const headers: Record<string, string> = e.status === 429 ? { "retry-after": "3600" } : {};
        return json({ error: e.code, ...e.extra }, e.status, headers);
      }
      console.error(e);
      return json({ error: "server_error" }, 500);
    }
  },
} satisfies ExportedHandler<Env>;
