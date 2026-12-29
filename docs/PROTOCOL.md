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
| `POST /api/mailboxes {publicKey, tzOffset, inviteCode?}` | app | `201 {id, token}`. The token is shown once; the server keeps only its SHA-256. |
| `GET /api/m/:id` | website | `{publicKey, full, resetsAt}` |
| `POST /api/m/:id/letters {v, epk, n, ct}` | website | `201`, or `409 mailbox_full {resetsAt}`, `400 bad_letter`, `404` |
| `GET /api/me` | app | `{id, capacity, weekCount, pending, openedToday, nextOpenAt}` |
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
