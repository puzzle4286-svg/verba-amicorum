# Postbox protocol

## Parties

- **Owner**: runs the Flutter app. Holds an X25519 private key; it never leaves the device.
- **Sender**: anyone with the owner's link. Uses the website; no account.
- **Server**: one Cloudflare Worker + D1. Stores public keys and opaque encrypted letters.

## Letter encryption (website → owner)

Implemented in `server/public/crypto.js` (sender) and `app/lib/core/crypto.dart` (owner).

1. Sender fetches the owner's public key `rpk` (32 bytes) from `GET /api/m/:id`.
2. Sender makes an ephemeral X25519 key pair `(esk, epk)`; `shared = X25519(esk, rpk)`.
3. `key = HKDF-SHA256(ikm = shared, salt = epk ‖ rpk, info = "postbox-v1")`, 32 bytes.
4. Plaintext is JSON `{"m": message, "n": name}` (message ≤ 50 characters, name ≤ 15),
   padded with spaces to exactly 512 bytes, so every letter has the same size.
5. `ct = AES-256-GCM(key, nonce = 12 random bytes, plaintext)`; the 16-byte tag is appended.
6. Sent: `{ "v": 1, "epk", "n" (nonce), "ct" }`, all base64url without padding.

The owner recomputes `shared = X25519(rsk, epk)` and reverses steps 3–5.
`app/test/fixtures/vector.json` (made by `tools/gen-test-vector.mjs`) is a letter encrypted by
the website code; the Dart tests must decrypt it.

## API

All JSON. Owner calls send `Authorization: Bearer <token>` and `X-Tz-Offset: <minutes east of UTC>`.

| Call | Who | Result |
|---|---|---|
| `POST /api/mailboxes {publicKey, tzOffset, inviteCode?}` | app | `201 {id, token}` (`id` is the public link id). The token is shown once; the server keeps only its SHA-256. `403 registrations_closed`, `403 bad_invite_code`, `429`. |
| `GET /api/m/:id` | website | `{publicKey, paused, full, resetsAt}` |
| `GET /api/m/:id/challenge` | website | `{id, salt, bits}`: a single-use proof-of-work challenge (see below). `409`, `423`, `429`. |
| `POST /api/m/:id/letters {v, epk, n, ct, pow: {id, counter}}` | website | `201`, or `409 mailbox_full {resetsAt}`, `423 mailbox_paused`, `429 rate_limited`, `403 bad_pow`, `400 bad_letter`, `404` |
| `GET /api/me` | app | `{id, paused, capacity, weekCount, pending, openedToday, nextOpenAt}` |
| `POST /api/me/pause {paused}` | app | status. While paused, senders get `423`. |
| `POST /api/me/rotate-link` | app | `{id}`: a new public link id. The old link stops working at once; letters are kept. |
| `POST /api/me/open` | app | `{letter}` (oldest unopened), or `429 already_opened_today`, `404 nothing_waiting` |
| `GET /api/me/letters` | app | `{letters: [...]}` opened letters, newest first |

## Rules enforced by the server

- **Weekly cap**: at most `WEEKLY_CAPACITY` (default 7) letters per mailbox per calendar week
  (Monday–Sunday in the owner's time zone). Checked and inserted in one SQL statement, so
  concurrent senders cannot overshoot.
- **One letter a day**: `open` hands out at most one letter per local day, oldest first, in one
  atomic statement. Unopened letters are never sent to the app, so the limit holds even for a
  modified client.
- The owner's time zone is the last `X-Tz-Offset` the app sent.

## What the server can and cannot see

Cannot: message text, sender names, the private key.
Can: when letters arrive and are opened, how many, sender IPs (Cloudflare), the public key.

## Abuse controls

The sending page is public, so it is the thing to defend.

| Control | Detail |
|---|---|
| Weekly cap | 7 letters per mailbox per week, checked atomically. Bounds the damage of any attack. |
| Per-client limits | A client (hashed IP; IPv6 grouped by /64) may send 2 letters a day to one mailbox (`PER_IP_DAILY`) and 10 an hour overall, ask for 30 challenges an hour, and register 5 mailboxes a day. Raw IPs are never stored: only a hash with a random per-deployment salt, which expires. |
| Proof of work | Each letter needs a fresh single-use challenge: find `counter` with `SHA-256("<salt>:<counter>")` starting with `bits` zero bits (`POW_BITS`, default 16, about 65,000 hashes, a second or two in a browser). Challenges expire after 10 minutes and are bound to one mailbox. |
| Same-origin JSON only | Every POST must be `application/json` and, if it has an `Origin`, from the site itself. Other sites can't make a visitor's browser post letters. |
| Registration | At most `MAX_MAILBOXES` (default 25) mailboxes per deployment, optional `INVITE_CODE`, 5 per client per day. |
| Owner controls | Pause the mailbox, or replace the link if it leaks. |
| Headers | Site: strict CSP (`script-src 'self'`, no inline script, no framing), `nosniff`, `no-referrer` (the link is the credential), HSTS. API: `no-store` and the same basics. |

What this does **not** stop: someone with your link and many different IP addresses can still use up a week's slots, slowly. Pause or replace the link if that happens. Cloudflare's network-level DDoS protection covers volumetric floods.
