# Verba Amicorum protocol

## Parties

- **Owner**: runs the Flutter app. Holds an X25519 private key; it never leaves the device.
- **Sender**: anyone with the owner's code or link. Uses the website; no account.
- **Server**: one Cloudflare Worker + D1. Stores public keys and opaque encrypted letters until delivered.

## Letter encryption (website → owner)

Implemented in `app/lib/core/crypto.dart` (the sending website and the owner's app share it). `server/test/crypto-reference.js` is an independent WebCrypto implementation used only by tests, to prove both sides agree.

1. Sender fetches the owner's public key `rpk` (32 bytes) from `GET /api/m/:id`.
2. Sender makes an ephemeral X25519 key pair `(esk, epk)`; `shared = X25519(esk, rpk)`.
3. `key = HKDF-SHA256(ikm = shared, salt = epk ‖ rpk, info = "verba-v1")`, 32 bytes.
4. Plaintext is JSON `{"m": message, "n": name}` (message ≤ 150 characters, name ≤ 15),
   padded with spaces to exactly 1024 bytes, so every letter has the same size.
5. `ct = AES-256-GCM(key, nonce = 12 random bytes, plaintext)`; the 16-byte tag is appended.
6. Sent: `{ "v": 1, "epk", "n" (nonce), "ct", "captcha" }`, the first four base64url without padding.

The owner recomputes `shared = X25519(rsk, epk)` and reverses steps 3–5.
`app/test/fixtures/vector.json` (made by `tools/gen-test-vector.mjs`) is a letter encrypted by the
independent JS reference; the Dart tests must decrypt it. `server/test/fixtures/dart-letter.json` is the
other way round: a letter written by the Dart code, which the server tests must decrypt.

## API

All JSON. Owner calls send `Authorization: Bearer <token>` and `X-Tz-Offset: <minutes east of UTC>`.
The public `:id` is the **recipient code** in lower case without dashes (`abcdefghjkmn`).

| Call | Who | Result |
|---|---|---|
| `POST /api/mailboxes {publicKey, tzOffset, inviteCode}` | app | `201 {id, token}` (`id` is the code). The token is shown once; the server keeps only its SHA-256. `403 bad_invite_code`, `429`. |
| `GET /api/m/:id` | website | `{publicKey, paused, full, count, capacity, resetsAt, style, turnstileSiteKey}`. `style` is `{appearance, accent, font, bg}`: how the owner wants the page to look. |
| `POST /api/m/:id/letters {v, epk, n, ct, captcha}` | website | `201`, or `409 mailbox_full {resetsAt}`, `423 mailbox_paused`, `403 bad_captcha`, `429 rate_limited`, `400 bad_letter`, `404` |
| `GET /api/me` | app | `{id, paused, capacity, weekCount}` |
| `GET /api/me/letters` | app | `{letters}`: every letter the server holds (up to 200), each `{id, epk, n, ct, receivedAt, revealDay, openedAt}`. `revealDay` is the local day number (days since 1970) the letter may be opened; `openedAt` is null until some device reports it. |
| `POST /api/me/opened {ids}` | app | Records that these letters were opened (once; nothing is deleted), so other devices show them as opened. |
| `POST /api/me/pause {paused}` | app | status. While paused, senders get `423`. |
| `POST /api/me/style {appearance, accent, font, bg}` | app | The look of your sending page. Only known names are accepted (`400 bad_style`). The app sends it when it closes, if it changed. |
| `POST /api/me/rotate-link` | app | `{id}`: a new code. The old one stops working at once; letters are kept. |
| `POST /api/me/clear-letters` | app | `{ok}`: every letter the server holds is deleted; this week's count starts over; the code stays. |
| `POST /api/me/reset` | app | `{id}`: every letter is deleted and the code changes. |

## Rules enforced by the server

- **Weekly cap**: at most `WEEKLY_CAPACITY` (default 7) letters per mailbox per calendar week
  (Monday to Sunday in the owner's time zone). The count lives on the mailbox row and is bumped in the
  same transaction that stores the letter, so concurrent senders cannot overshoot.
- **Delivered the week after**: a letter sent in week N gets a `revealDay` in week N+1: the first letter of
  the week on Monday, the second on Tuesday, and so on, so all 7 slots are usable any day of the week and a
  week's batch is complete when the week ends. The app downloads everything but opens at most one per day,
  oldest first. This is enforced by the app, not the server: the letters are ciphertext only the owner can read.
- **Kept through the week after arrival**: opening deletes nothing. A daily job deletes letters from before
  last week (in the owner's time zone), so a letter sent in week N stays through the whole of week N+1 (its
  delivery week) and a device that was not opened until then still gets all of it.
- The owner's time zone is the last `X-Tz-Offset` the app sent.

## Invite codes

An admin runs `npm run invite` (`server/scripts/invite.mjs`). It makes random 12-character codes
(`ABCD-EFGH-JKMN`, about 60 bits), stores only `SHA-256(code)` with an expiry, and prints the codes once.
`POST /api/mailboxes` creates the mailbox and deletes the invite in one transaction, so a code works once
even if two requests race. Codes are matched ignoring case, dashes and spaces.

## Abuse controls

The sending page is public, so it is the thing to defend.

| Control | Detail |
|---|---|
| Human check | Every letter needs a fresh Cloudflare Turnstile token, verified server-side (single use). If Turnstile is not configured or unreachable, letters are refused. |
| Weekly cap | 7 letters per mailbox per week. Bounds the damage of any attack. |
| Per-client limits | A client (hashed IP; IPv6 grouped by /64) may send 60 letters an hour in total (a person can write to many mailboxes and fill one), miss at most 20 codes an hour (stops scanning for codes), and try 5 invite codes a day. Raw IPs are never stored: only a hash with a random per-deployment salt, deleted within two days. |
| Same-origin JSON only | Every POST must be `application/json` and, if it has an `Origin`, from the site itself. Other sites can't make a visitor's browser post letters. |
| Owner controls | Pause the mailbox; get a new code and link; reset. |
| Headers | Site: strict CSP (scripts only from the site and Turnstile, no inline script, no framing), `nosniff`, `no-referrer` (the link is the credential), HSTS. API: `no-store` and the same basics. |

What this does **not** stop: someone with a code and many different IP addresses solving many human checks
can still use up a week's slots, slowly. Pause or replace the code if that happens. Cloudflare's network-level
DDoS protection covers volumetric floods.

## What the server can and cannot see

Cannot: message text, sender names, the private key.
Can: when letters arrive and are opened, how many, sender IPs (Cloudflare, and a salted hash for limits),
the public key.
