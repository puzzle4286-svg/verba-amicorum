// The server owner's view: which mailboxes exist, when each app last checked in, and how many
// (still encrypted) letters each holds. Letter text is never readable here: only the mailbox's
// owner has the key. Protected by the ADMIN_TOKEN secret; without it these routes do not exist.
import { clientKey, hit, HOUR } from "./security";
import { HttpError, json, randomBytes, readJson, sha256Hex, type Env } from "./util";

async function requireAdmin(req: Request, env: Env, now: number) {
  if (!env.ADMIN_TOKEN) throw new HttpError(404, "not_found");
  // Wrong guesses are limited per visitor (10 an hour), so the token cannot be guessed. Correct requests
  // do not count: the page makes several calls per action.
  const who = await clientKey(env, req);
  const window = Math.floor(now / HOUR);
  const row = await env.DB.prepare("SELECT count FROM rate_limits WHERE key = ?1 AND window = ?2")
    .bind(`adminfail:${who}`, window)
    .first<{ count: number }>();
  if ((row?.count ?? 0) >= 10) throw new HttpError(429, "rate_limited");
  const given = /^Bearer (.{1,200})$/.exec(req.headers.get("authorization") ?? "")?.[1] ?? "";
  // Compare hashes: same length, no early exit on the first wrong character.
  const [a, b] = await Promise.all([sha256Hex(given), sha256Hex(env.ADMIN_TOKEN)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  if (diff !== 0) {
    await hit(env, "adminfail", who, HOUR, 10, now);
    throw new HttpError(401, "unauthorized");
  }
}

export async function listMailboxes(req: Request, env: Env, now: number) {
  await requireAdmin(req, env, now);
  const boxes = await env.DB.prepare(
    `SELECT id, created_at, last_seen_at, tz_offset, paused, week_count, week_idx, weekly_capacity
       FROM mailboxes ORDER BY last_seen_at DESC, created_at DESC`,
  ).all<Record<string, number | string>>();
  const letters = await env.DB.prepare(
    `SELECT id, mailbox_id, received_at, reveal_day, opened_at, substr(ct, 1, 24) AS ct_start, length(ct) AS ct_len
       FROM letters ORDER BY received_at DESC`,
  ).all<Record<string, number | string | null>>();
  const byBox = new Map<string, unknown[]>();
  for (const l of letters.results) {
    const list = byBox.get(l.mailbox_id as string) ?? [];
    list.push({
      id: l.id,
      receivedAt: l.received_at,
      revealDay: l.reveal_day,
      openedAt: l.opened_at,
      encrypted: `${l.ct_start}… (${l.ct_len} characters)`,
    });
    byBox.set(l.mailbox_id as string, list);
  }
  return json({
    now,
    mailboxes: boxes.results.map((b) => ({
      id: b.id,
      createdAt: b.created_at,
      lastSeenAt: b.last_seen_at || null,
      paused: !!b.paused,
      tzOffset: b.tz_offset,
      letters: byBox.get(b.id as string) ?? [],
    })),
  });
}

export async function deleteMailbox(req: Request, env: Env, id: string, now: number) {
  await requireAdmin(req, env, now);
  // Letters go with it (ON DELETE CASCADE).
  const res = await env.DB.prepare("DELETE FROM mailboxes WHERE id = ?1").bind(id).run();
  if (!res.meta.changes) throw new HttpError(404, "no_such_mailbox");
  return json({ ok: true });
}

// ---- Invite codes ----------------------------------------------------------

// No I, L, O, 0, 1: easy to read out and type (same as scripts/invite.mjs).
const ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

function makeCode(): string {
  const out: string[] = [];
  while (out.length < 12) {
    for (const b of randomBytes(24)) {
      if (b < 248 && out.length < 12) out.push(ALPHABET[b % 31]); // 248 = 8 * 31: no bias
    }
  }
  return out.join("").replace(/(.{4})(?=.)/g, "$1-");
}

export async function listInvites(req: Request, env: Env, now: number) {
  await requireAdmin(req, env, now);
  const rows = await env.DB.prepare(
    "SELECT rowid AS id, code, created_at, expires_at, given_out, used_at FROM invites ORDER BY created_at DESC, rowid DESC",
  ).all<Record<string, number | string | null>>();
  return json({
    now,
    invites: rows.results.map((r) => ({
      id: r.id,
      code: r.code, // null once used (or made before codes were kept)
      createdAt: r.created_at || null,
      expiresAt: r.expires_at,
      givenOut: !!r.given_out,
      usedAt: r.used_at,
    })),
  });
}

export async function createInvites(req: Request, env: Env, now: number) {
  await requireAdmin(req, env, now);
  const body = await readJson(req);
  const count = Number(body.count ?? 1);
  const days = Number(body.days ?? 30);
  if (!Number.isInteger(count) || count < 1 || count > 50 || !Number.isInteger(days) || days < 1 || days > 365) {
    throw new HttpError(400, "bad_request");
  }
  const codes = Array.from({ length: count }, makeCode);
  const expires = now + days * 86_400_000;
  await env.DB.batch(
    await Promise.all(
      codes.map(async (c) =>
        env.DB.prepare("INSERT INTO invites (code_hash, expires_at, code, created_at) VALUES (?1, ?2, ?3, ?4)").bind(
          await sha256Hex(c.replace(/-/g, "")),
          expires,
          c,
          now,
        ),
      ),
    ),
  );
  return json({ codes }, 201);
}

export async function markGivenOut(req: Request, env: Env, id: number, now: number) {
  await requireAdmin(req, env, now);
  const body = await readJson(req);
  if (typeof body.givenOut !== "boolean") throw new HttpError(400, "bad_request");
  const res = await env.DB.prepare("UPDATE invites SET given_out = ?2 WHERE rowid = ?1")
    .bind(id, body.givenOut ? 1 : 0)
    .run();
  if (!res.meta.changes) throw new HttpError(404, "no_such_invite");
  return json({ ok: true });
}

export async function deleteInvite(req: Request, env: Env, id: number, now: number) {
  await requireAdmin(req, env, now);
  const res = await env.DB.prepare("DELETE FROM invites WHERE rowid = ?1").bind(id).run();
  if (!res.meta.changes) throw new HttpError(404, "no_such_invite");
  return json({ ok: true });
}
