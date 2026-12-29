# Postbox

A private mailbox. You install the desktop app and get a **code** (and a link). Anyone with the code
can leave you a short letter (50 characters, plus an optional 15-character name). Letters are encrypted
in the sender's browser; only your app can read them. You open **one letter a day**, and a mailbox takes
at most **7 letters a week**. After that it is full until Monday, and the website says so.

```
sender's browser ──encrypts──▶ Cloudflare Worker + D1 ◀──fetches── Flutter desktop app
 (server/public)               (server/src, holds ciphertext       (app/, holds the key and
                                until you open it)                  your opened letters)
```

| Folder | What |
|---|---|
| `server/` | Cloudflare Worker: the API and the sending website, one deploy. D1 database. |
| `app/` | Flutter desktop app (Linux, Windows, macOS). |
| `docs/PROTOCOL.md` | Encryption scheme, API, rules. Read this to trust it. |
| `tools/` | Test-vector generator and a script that sends a letter like the website does. |

## How people use it

- **Guests** open the site, type the recipient's code (`ABCD-EFGH-JKMN`) or follow their link, pass a
  human check, and write a letter. They can write to any number of mailboxes and send all 7 letters a
  week to one. The page shows how full the mailbox is; when it is full they are told to come back next week.
- **Owners** need a one-time invite code from you (the admin). One code, one mailbox. They can pause the
  mailbox, get a **new code and link** (letters kept), or **reset** it (every letter deleted, new code).

## 1. Deploy the server (Cloudflare free tier)

You need a Cloudflare account (email verified) and Node 22+.

```bash
cd server
npm install
npx wrangler login
npx wrangler d1 create postbox
```

Put the printed `database_id` in `server/wrangler.jsonc`. If Wrangler offers to add the binding for
you, answer **n** (it is already there, named `DB`). Then:

```bash
npm run migrate:remote
```

**Human check (Cloudflare Turnstile, free).** Create a widget for your site's domain, put its public
site key in `TURNSTILE_SITE_KEY` in `wrangler.jsonc`, and store the secret:

```bash
npx cf auth login
npx cf turnstile widgets create --body '{"name":"Postbox","domains":["postbox.<you>.workers.dev"],"mode":"managed"}'
npx wrangler secret put TURNSTILE_SECRET     # paste the "secret" from the output
```

Letters are refused until the secret is set. Then deploy:

```bash
npm run deploy
```

It prints your URL, e.g. `https://postbox.<you>.workers.dev`.

## 2. Give someone access (admin)

```bash
cd server
npm run invite                  # one code, valid 30 days
npm run invite -- 5 --days 7    # five codes, valid 7 days
```

The code is printed once; the server stores only a hash. It works exactly once and is then deleted.
Send it to the person together with the server address. They paste both on the app's first screen.

## 3. Run the app

```bash
cd app
flutter run -d linux --dart-define=POSTBOX_SERVER=https://postbox.<you>.workers.dev
```

(or `-d windows` / `-d macos`). First start: server address (pre-filled if you set `POSTBOX_SERVER`),
the invite code, **Create my mailbox**. Share your code or link from the **Today** tab.

To ship a build with your server pre-filled: `flutter build linux --dart-define=POSTBOX_SERVER=...`.

**Back up your key** (Settings → Backup key). It brings your mailbox back on a new device. Opened
letters are saved on the device that opened them and are not part of the backup.

## What the server keeps

Only what it needs, and nothing longer:

- A letter, encrypted, from when it arrives until you open it and the app confirms it saved it. Then
  it is deleted. Letters nobody collects are deleted after 30 days (`LETTER_TTL_DAYS`).
- On your mailbox row: your public key, a hashed token, the code, the week's letter count and when you
  last opened one. No sender names, no message text, no history.
- Invite codes, as hashes, until used or expired. Rate-limit counters keyed by a salted hash of the
  visitor's IP, deleted within two days. A daily job (`triggers.crons`) cleans up.

## Develop

```bash
# server: typecheck + tests (real D1 via Miniflare, Turnstile faked)
cd server && npm run typecheck && npm test

# app: analyze + tests
cd app && flutter analyze && flutter test

# run everything locally with Cloudflare's always-pass Turnstile test keys
cd server && cp .dev.vars.example .dev.vars
cd server && npx wrangler d1 migrations apply postbox --local
cd server && npm run dev
cd server && npm run invite -- 1 --local        # a code for the local database
cd app && flutter run -d linux --dart-define=POSTBOX_SERVER=http://localhost:8787

# end-to-end: invite, website crypto, Worker, Dart app (needs `npm run dev` running)
cd app && POSTBOX_E2E_SERVER=http://localhost:8787 flutter test test/e2e_test.dart
```

CI (`.github/workflows/ci.yml`) runs the server and app checks. `deploy-server.yml` is a manual
deploy; it needs `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` repository secrets.

## Limits of this MVP

- **The server serves the website's JavaScript.** Whoever controls it could serve a page that reads
  letters before encryption. You run the server, so that's you.
- **Metadata is visible to the server:** when letters arrive and open, counts, and (briefly, hashed) visitor
  addresses. Letter length is hidden (all letters are padded to the same size).
- **A determined attacker with your code and many addresses can still fill a week's 7 slots**, slowly.
  Turnstile, per-address limits and the strict CSP make that costly; pause the mailbox or get a new code
  if it happens. See `docs/PROTOCOL.md`.
- **Opened letters exist only on the device that opened them.** Lose the device, lose them.
- **The private key lives in a file** in the app's data folder (mode 600), not the OS keychain.
- The sending website needs a browser with WebCrypto X25519 (Chrome 133+, Firefox 130+, Safari 17+).
- No push notifications; the app checks on start, on focus, and every 5 minutes.
- Desktop only for now.

See `docs/DECISIONS.md` for design choices.
