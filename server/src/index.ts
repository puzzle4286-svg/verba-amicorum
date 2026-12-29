import { DAY, clampOffset, dayStartUtc, nextWeekStartUtc, weekIndex } from "./time";

export interface Env {
  DB: D1Database;
  ASSETS: Fetcher;
  WEEKLY_CAPACITY?: string;
  INVITE_CODE?: string;
}

// ---- Wire format (see docs/PROTOCOL.md) ----------------------------------
// Every letter is exactly this size, so the server learns nothing about length.
const PLAINTEXT_BYTES = 512;
const B64_RE = /^[A-Za-z0-9_-]+$/;
const LEN_PUBKEY = 43; // 32 bytes, base64url without padding
const LEN_NONCE = 16; // 12 bytes
const LEN_CT = Math.ceil(((PLAINTEXT_BYTES + 16) * 4) / 3); // 704
const MAX_BODY = 4096;
const ID_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";

class HttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    public extra: Record<string, unknown> = {},
  ) {
    super(code);
  }
}

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

function randomBytes(n: number): Uint8Array {
  return crypto.getRandomValues(new Uint8Array(n));
}

function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function newId(): string {
  let id = "";
  for (const b of randomBytes(12)) id += ID_ALPHABET[b % ID_ALPHABET.length];
  return id;
}

async function sha256Hex(text: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function readJson(req: Request): Promise<Record<string, unknown>> {
  const text = await req.text();
  if (text.length > MAX_BODY) throw new HttpError(413, "too_large");
  try {
    const v = JSON.parse(text);
    if (v && typeof v === "object" && !Array.isArray(v)) return v as Record<string, unknown>;
  } catch {
    /* fall through */
  }
  throw new HttpError(400, "bad_json");
}

const capacityOf = (env: Env) => {
  const n = Number(env.WEEKLY_CAPACITY);
  return Number.isInteger(n) && n > 0 && n <= 1000 ? n : 7;
};

interface Mailbox {
  id: string;
  public_key: string;
  tz_offset: number;
  weekly_capacity: number;
}

// ---- Handlers ------------------------------------------------------------

/** App install -> new mailbox. Returns the secret token once. */
async function createMailbox(req: Request, env: Env, now: number) {
  const body = await readJson(req);
  if (env.INVITE_CODE) {
    const given = await sha256Hex(String(body.inviteCode ?? ""));
    if (given !== (await sha256Hex(env.INVITE_CODE))) throw new HttpError(403, "bad_invite_code");
  }
  const publicKey = body.publicKey;
  if (typeof publicKey !== "string" || publicKey.length !== LEN_PUBKEY || !B64_RE.test(publicKey)) {
    throw new HttpError(400, "bad_public_key");
  }
  const id = newId();
  const token = b64url(randomBytes(32));
  await env.DB.prepare(
    "INSERT INTO mailboxes (id, public_key, token_hash, tz_offset, weekly_capacity, created_at) VALUES (?1,?2,?3,?4,?5,?6)",
  )
    .bind(id, publicKey, await sha256Hex(token), clampOffset(body.tzOffset), capacityOf(env), now)
    .run();
  return json({ id, token }, 201);
}

async function loadMailbox(env: Env, id: string): Promise<Mailbox> {
  const row = await env.DB.prepare(
    "SELECT id, public_key, tz_offset, weekly_capacity FROM mailboxes WHERE id = ?1",
  )
    .bind(id)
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

/** Public: what the sending website needs. */
async function publicInfo(env: Env, id: string, now: number) {
  const mb = await loadMailbox(env, id);
  const full = (await weekCount(env, mb, now)) >= mb.weekly_capacity;
  return json({
    publicKey: mb.public_key,
    full,
    resetsAt: full ? new Date(nextWeekStartUtc(now, mb.tz_offset)).toISOString() : null,
  });
}

/** Public: drop an encrypted letter in. Atomic against the weekly cap. */
async function postLetter(req: Request, env: Env, id: string, now: number) {
  const body = await readJson(req);
  const { v, epk, n, ct } = body;
  const ok = (s: unknown, len: number) =>
    typeof s === "string" && s.length === len && B64_RE.test(s);
  if (v !== 1 || !ok(epk, LEN_PUBKEY) || !ok(n, LEN_NONCE) || !ok(ct, LEN_CT)) {
    throw new HttpError(400, "bad_letter");
  }
  const mb = await loadMailbox(env, id);
  const res = await env.DB.prepare(
    `INSERT INTO letters (mailbox_id, week, epk, nonce, ct, received_at)
     SELECT ?1, ?2, ?3, ?4, ?5, ?6
     WHERE (SELECT COUNT(*) FROM letters WHERE mailbox_id = ?1 AND week = ?2) < ?7`,
  )
    .bind(id, weekIndex(now, mb.tz_offset), epk, n, ct, now, mb.weekly_capacity)
    .run();
  if (!res.meta.changes) {
    throw new HttpError(409, "mailbox_full", {
      resetsAt: new Date(nextWeekStartUtc(now, mb.tz_offset)).toISOString(),
    });
  }
  return json({ ok: true }, 201);
}

/** Owner auth: `Authorization: Bearer <token>`, plus `X-Tz-Offset` (minutes east of UTC). */
async function authenticate(req: Request, env: Env): Promise<Mailbox> {
  const m = /^Bearer ([A-Za-z0-9_-]{20,64})$/.exec(req.headers.get("authorization") ?? "");
  if (!m) throw new HttpError(401, "unauthorized");
  const mb = await env.DB.prepare(
    "SELECT id, public_key, tz_offset, weekly_capacity FROM mailboxes WHERE token_hash = ?1",
  )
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
    id: mb.id,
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

// ---- Router --------------------------------------------------------------

async function route(req: Request, env: Env): Promise<Response> {
  const now = Date.now();
  const { pathname } = new URL(req.url);
  const method = req.method;
  let m: RegExpExecArray | null;

  if (pathname === "/api/mailboxes" && method === "POST") return createMailbox(req, env, now);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})$/.exec(pathname)) && method === "GET") return publicInfo(env, m[1], now);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})\/letters$/.exec(pathname)) && method === "POST") {
    return postLetter(req, env, m[1], now);
  }
  if (pathname === "/api/me" && method === "GET") return status(env, await authenticate(req, env), now);
  if (pathname === "/api/me/open" && method === "POST") return openNext(env, await authenticate(req, env), now);
  if (pathname === "/api/me/letters" && method === "GET") return listOpened(env, await authenticate(req, env));
  throw new HttpError(404, "not_found");
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    if (!new URL(req.url).pathname.startsWith("/api/")) return env.ASSETS.fetch(req);
    try {
      return await route(req, env);
    } catch (e) {
      if (e instanceof HttpError) return json({ error: e.code, ...e.extra }, e.status);
      console.error(e);
      return json({ error: "server_error" }, 500);
    }
  },
} satisfies ExportedHandler<Env>;
