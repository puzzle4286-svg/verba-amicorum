import {
  createInvites,
  deleteInvite,
  deleteMailbox,
  listInvites,
  listMailboxes,
  markGivenOut,
} from "./admin";
import { parseStyle, readStyle } from "./style";
import { HOUR, checkPost, clientKey, hit, prune, verifyTurnstile } from "./security";
import { DAY, clampOffset, nextWeekStartUtc, weekIndex } from "./time";
import {
  Env,
  HttpError,
  b64url,
  intVar,
  json,
  normalizeInvite,
  randomBytes,
  readJson,
  sha256Hex,
} from "./util";

export type { Env };

// ---- Wire format (see docs/PROTOCOL.md) ----------------------------------
// Every letter is exactly this size, so the server learns nothing about length.
const PLAINTEXT_BYTES = 1024;
const B64_RE = /^[A-Za-z0-9_-]+$/;
const LEN_PUBKEY = 43; // 32 bytes, base64url without padding
const LEN_NONCE = 16; // 12 bytes
const LEN_CT = Math.ceil(((PLAINTEXT_BYTES + 16) * 4) / 3); // 1387
/** No i, l, o, 0, 1: easy to read out and type. */
const ID_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";

function newId(): string {
  let id = "";
  for (const b of randomBytes(12)) id += ID_ALPHABET[b % ID_ALPHABET.length];
  return id;
}

interface Mailbox {
  id: string; // internal, never public
  link_id: string; // the recipient code / link id; the owner can replace it
  public_key: string;
  tz_offset: number;
  weekly_capacity: number;
  paused: number;
  week_idx: number;
  week_count: number;
  last_reveal_day: number;
  last_seen_at: number;
  style: string;
}

const MAILBOX_COLS =
  "id, link_id, public_key, tz_offset, weekly_capacity, paused, week_idx, week_count, last_reveal_day, last_seen_at, style";

/** Letters received in the current week. The counter lives on the mailbox row. */
const weekCount = (mb: Mailbox, now: number) =>
  mb.week_idx === weekIndex(now, mb.tz_offset) ? mb.week_count : 0;

/** The local day number of the Monday that starts the week after [now]'s. */
const nextMonday = (now: number, offset: number) => (weekIndex(now, offset) + 1) * 7 - 3;

/**
 * How many more letters this mailbox takes this week. Letters sent this week are delivered next week,
 * one a day from Monday, so every one of the weekly slots is always usable.
 */
function room(mb: Mailbox, now: number): number {
  return Math.max(0, mb.weekly_capacity - weekCount(mb, now));
}

// ---- Registration ----------------------------------------------------------

/** App install + one-time invite code -> new mailbox. Returns the code/link id and the secret token (once). */
async function createMailbox(req: Request, env: Env, now: number) {
  const body = await readJson(req);
  // Count every attempt, including wrong codes.
  if (!(await hit(env, "reg", await clientKey(env, req), DAY, 5, now))) {
    throw new HttpError(429, "rate_limited");
  }
  const publicKey = body.publicKey;
  if (typeof publicKey !== "string" || publicKey.length !== LEN_PUBKEY || !B64_RE.test(publicKey)) {
    throw new HttpError(400, "bad_public_key");
  }
  const invite = normalizeInvite(body.inviteCode);
  if (invite.length < 8) throw new HttpError(403, "bad_invite_code");
  const codeHash = await sha256Hex(invite);

  const id = newId();
  const linkId = newId();
  const token = b64url(randomBytes(32));
  // One transaction: the mailbox is created only if the code is valid, and the code is then
  // marked used, so it works exactly once even if two requests race.
  const [created] = await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO mailboxes (id, link_id, public_key, token_hash, tz_offset, weekly_capacity, created_at)
       SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7
       WHERE EXISTS (SELECT 1 FROM invites WHERE code_hash = ?8 AND expires_at > ?7 AND used_at IS NULL)`,
    ).bind(
      id,
      linkId,
      publicKey,
      await sha256Hex(token),
      clampOffset(body.tzOffset),
      intVar(env.WEEKLY_CAPACITY, 7, 1, 1000),
      now,
      codeHash,
    ),
    // Keep the row (without the code) so the owner can see when it was used.
    env.DB.prepare("UPDATE invites SET used_at = ?2, code = NULL WHERE code_hash = ?1 AND changes() > 0").bind(codeHash, now),
  ]);
  if (!created.meta.changes) throw new HttpError(403, "bad_invite_code");
  return json({ id: linkId, token }, 201);
}

// ---- Public: the sending website -------------------------------------------

async function loadByLink(env: Env, linkId: string): Promise<Mailbox | null> {
  return env.DB.prepare(`SELECT ${MAILBOX_COLS} FROM mailboxes WHERE link_id = ?1`)
    .bind(linkId)
    .first<Mailbox>();
}

const resetsAt = (mb: Mailbox, now: number) => new Date(nextWeekStartUtc(now, mb.tz_offset)).toISOString();

/** Looks a code up. Wrong guesses are rate limited so codes can't be scanned for. */
async function requireMailbox(req: Request, env: Env, linkId: string, now: number): Promise<Mailbox> {
  const mb = await loadByLink(env, linkId);
  if (mb) return mb;
  if (!(await hit(env, "miss", await clientKey(env, req), HOUR, 20, now))) {
    throw new HttpError(429, "rate_limited");
  }
  throw new HttpError(404, "no_such_mailbox");
}

async function publicInfo(req: Request, env: Env, linkId: string, now: number) {
  const mb = await requireMailbox(req, env, linkId, now);
  const count = weekCount(mb, now);
  const left = room(mb, now);
  const full = left <= 0;
  return json({
    publicKey: mb.public_key,
    paused: !!mb.paused,
    full,
    count,
    capacity: count + left,
    resetsAt: full ? resetsAt(mb, now) : null,
    style: readStyle(mb.style),
    turnstileSiteKey: env.TURNSTILE_SITE_KEY ?? null,
  });
}

/** Drop an encrypted letter in. Atomic against the weekly cap. */
async function postLetter(req: Request, env: Env, linkId: string, now: number) {
  const { v, epk, n, ct, captcha } = await readJson(req);
  const ok = (s: unknown, len: number) => typeof s === "string" && s.length === len && B64_RE.test(s);
  if (v !== 1 || !ok(epk, LEN_PUBKEY) || !ok(n, LEN_NONCE) || !ok(ct, LEN_CT)) {
    throw new HttpError(400, "bad_letter");
  }
  const mb = await requireMailbox(req, env, linkId, now);
  if (mb.paused) throw new HttpError(423, "mailbox_paused");
  if (room(mb, now) <= 0) {
    throw new HttpError(409, "mailbox_full", { resetsAt: resetsAt(mb, now) });
  }

  // A person can write a lot of letters to a lot of mailboxes, but not hundreds an hour.
  if (!(await hit(env, "l", await clientKey(env, req), HOUR, 60, now))) {
    throw new HttpError(429, "rate_limited");
  }
  await verifyTurnstile(env, captcha, req);

  const week = weekIndex(now, mb.tz_offset);
  const [bumped] = await env.DB.batch([
    // Take a slot (resetting the counter when a new week starts); only succeeds while there is room.
    env.DB.prepare(
      `UPDATE mailboxes
         SET week_idx = ?2, week_count = CASE WHEN week_idx = ?2 THEN week_count + 1 ELSE 1 END
       WHERE id = ?1 AND (week_idx <> ?2 OR week_count < weekly_capacity)`,
    ).bind(mb.id, week),
    // The letter is delivered next week: the first slot on Monday, the second on Tuesday, and so on.
    env.DB.prepare(
      `INSERT INTO letters (mailbox_id, week, epk, nonce, ct, received_at, reveal_day)
       SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7 + week_count - 1 FROM mailboxes WHERE id = ?1 AND changes() > 0`,
    ).bind(mb.id, week, epk, n, ct, now, nextMonday(now, mb.tz_offset)),
  ]);
  if (!bumped.meta.changes) throw new HttpError(409, "mailbox_full", { resetsAt: resetsAt(mb, now) });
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
  const seen = Date.now();
  if (seen - mb.last_seen_at > 10 * 60_000) {
    await env.DB.prepare("UPDATE mailboxes SET last_seen_at = ?1 WHERE id = ?2").bind(seen, mb.id).run();
    mb.last_seen_at = seen;
  }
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
  revealDay: r.reveal_day,
  openedAt: r.opened_at,
});

async function status(env: Env, mb: Mailbox, now: number) {
  return json({
    id: mb.link_id,
    paused: !!mb.paused,
    capacity: weekCount(mb, now) + room(mb, now),
    weekCount: weekCount(mb, now),
  });
}

/** Every letter the server still holds for this mailbox: this week's and last week's. Devices download what they lack. */
async function listLetters(env: Env, mb: Mailbox) {
  const res = await env.DB.prepare(
    `SELECT id, epk, nonce, ct, received_at, reveal_day, opened_at FROM letters
     WHERE mailbox_id = ?1 ORDER BY id LIMIT 200`,
  )
    .bind(mb.id)
    .all();
  return json({ letters: res.results.map(letterJson) });
}

/** A device opened these letters. Kept so the owner's other devices show them as opened too. */
async function markOpened(req: Request, env: Env, mb: Mailbox, now: number) {
  const { ids } = await readJson(req);
  if (!Array.isArray(ids) || ids.length > 100 || !ids.every((i) => Number.isSafeInteger(i))) {
    throw new HttpError(400, "bad_request");
  }
  await env.DB.prepare(
    `UPDATE letters SET opened_at = ?3 WHERE mailbox_id = ?1 AND opened_at IS NULL
       AND id IN (SELECT value FROM json_each(?2))`,
  )
    .bind(mb.id, JSON.stringify(ids), now)
    .run();
  return json({ ok: true });
}

/** Stop (or resume) accepting letters. */
async function setPaused(req: Request, env: Env, mb: Mailbox, now: number) {
  const { paused } = await readJson(req);
  if (typeof paused !== "boolean") throw new HttpError(400, "bad_request");
  await env.DB.prepare("UPDATE mailboxes SET paused = ?1 WHERE id = ?2").bind(paused ? 1 : 0, mb.id).run();
  return status(env, { ...mb, paused: paused ? 1 : 0 }, now);
}

/** The owner's look for their sending page. Only whitelisted names are stored. */
async function setStyle(req: Request, env: Env, mb: Mailbox) {
  const style = parseStyle(await readJson(req));
  await env.DB.prepare("UPDATE mailboxes SET style = ?1 WHERE id = ?2").bind(JSON.stringify(style), mb.id).run();
  return json({ ok: true });
}

/** New code and link; the old one stops working at once. Letters are kept. */
async function rotateLink(env: Env, mb: Mailbox) {
  const linkId = newId();
  await env.DB.prepare("UPDATE mailboxes SET link_id = ?1 WHERE id = ?2").bind(linkId, mb.id).run();
  return json({ id: linkId });
}

/** Start over: every letter is deleted (opened or not) and the code and link change. */
async function resetMailbox(env: Env, mb: Mailbox) {
  const linkId = newId();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM letters WHERE mailbox_id = ?1").bind(mb.id),
    env.DB.prepare(
      "UPDATE mailboxes SET link_id = ?1, week_idx = -1, week_count = 0, last_reveal_day = -1 WHERE id = ?2",
    ).bind(linkId, mb.id),
  ]);
  return json({ id: linkId });
}

/** Every letter the server holds is deleted and this week's count starts over. The code stays. */
async function clearLetters(env: Env, mb: Mailbox) {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM letters WHERE mailbox_id = ?1").bind(mb.id),
    env.DB.prepare("UPDATE mailboxes SET week_count = 0 WHERE id = ?1").bind(mb.id),
  ]);
  return json({ ok: true });
}

// ---- Router --------------------------------------------------------------

async function route(req: Request, env: Env): Promise<Response> {
  const now = Date.now();
  const { pathname } = new URL(req.url);
  const method = req.method;
  if (method === "POST" || method === "DELETE") checkPost(req);
  let m: RegExpExecArray | null;

  if (pathname === "/api/mailboxes" && method === "POST") return createMailbox(req, env, now);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})$/.exec(pathname)) && method === "GET") return publicInfo(req, env, m[1], now);
  if ((m = /^\/api\/m\/([a-z0-9]{6,32})\/letters$/.exec(pathname)) && method === "POST") {
    return postLetter(req, env, m[1], now);
  }
  if (pathname === "/api/me" && method === "GET") return status(env, await authenticate(req, env), now);
  if (pathname === "/api/me/letters" && method === "GET") return listLetters(env, await authenticate(req, env));
  if (pathname === "/api/me/opened" && method === "POST") return markOpened(req, env, await authenticate(req, env), now);
  if (pathname === "/api/me/pause" && method === "POST") return setPaused(req, env, await authenticate(req, env), now);
  if (pathname === "/api/me/style" && method === "POST") return setStyle(req, env, await authenticate(req, env));
  if (pathname === "/api/me/rotate-link" && method === "POST") return rotateLink(env, await authenticate(req, env));
  if (pathname === "/api/me/clear-letters" && method === "POST") return clearLetters(env, await authenticate(req, env));
  if (pathname === "/api/me/reset" && method === "POST") return resetMailbox(env, await authenticate(req, env));
  if (pathname === "/api/admin/mailboxes" && method === "GET") return listMailboxes(req, env, now);
  if ((m = /^\/api\/admin\/mailboxes\/([A-Za-z0-9_-]{1,64})$/.exec(pathname)) && method === "DELETE") {
    return deleteMailbox(req, env, m[1], now);
  }
  if (pathname === "/api/admin/invites" && method === "GET") return listInvites(req, env, now);
  if (pathname === "/api/admin/invites" && method === "POST") return createInvites(req, env, now);
  if ((m = /^\/api\/admin\/invites\/(\d{1,12})\/given$/.exec(pathname)) && method === "POST") {
    return markGivenOut(req, env, Number(m[1]), now);
  }
  if ((m = /^\/api\/admin\/invites\/(\d{1,12})$/.exec(pathname)) && method === "DELETE") {
    return deleteInvite(req, env, Number(m[1]), now);
  }
  throw new HttpError(404, "not_found");
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    if (!new URL(req.url).pathname.startsWith("/api/")) return env.ASSETS.fetch(req);
    try {
      return await route(req, env);
    } catch (e) {
      if (e instanceof HttpError) {
        const headers: Record<string, string> = e.status === 429 ? { "retry-after": "3600" } : {};
        return json({ error: e.code, ...e.extra }, e.status, headers);
      }
      console.error(e);
      return json({ error: "server_error" }, 500);
    }
  },

  // Daily housekeeping (see wrangler.jsonc "triggers").
  async scheduled(_controller: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(prune(env, Date.now()));
  },
} satisfies ExportedHandler<Env>;
