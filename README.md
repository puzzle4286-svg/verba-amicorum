# Postbox

A private mailbox. You install the desktop app and get a link. Anyone with the link can leave you
one short letter (50 characters, plus an optional 15-character name). Letters are encrypted in the
sender's browser; only your app can read them. You open **one letter a day**, and a mailbox takes
at most **7 letters a week**. After that it is full until Monday.

```
sender's browser ──encrypts──▶ Cloudflare Worker + D1 ◀──fetches── Flutter desktop app
 (server/public)               (server/src, stores ciphertext)      (app/, holds the key)
```

| Folder | What |
|---|---|
| `server/` | Cloudflare Worker: the API and the sending website, one deploy. D1 database. |
| `app/` | Flutter desktop app (Linux, Windows, macOS). |
| `docs/PROTOCOL.md` | Encryption scheme, API, rules. Read this to trust it. |
| `tools/` | Test-vector generator and a script that sends a letter like the website does. |

Anyone can use it: each app install creates its own mailbox (own key, own link) on whatever server
it points to, so you can hand the app to friends.

## 1. Deploy the server (Cloudflare free tier)

You need a Cloudflare account and Node 22+.

```bash
cd server
npm install
npx wrangler login
npx wrangler d1 create postbox
```

Copy the `database_id` it prints into `server/wrangler.jsonc`. If Wrangler offers to add the
binding for you, answer **n** (the config already has it, named `DB`). Then:

```bash
npm run migrate:remote
npm run deploy
```

It prints your URL, e.g. `https://postbox.<you>.workers.dev`.

**Optional:** require an invite code to create mailboxes. Without it, anyone who finds your server
address can create a mailbox until `MAX_MAILBOXES` (25) is reached, at most 5 a day per address.

```bash
npx wrangler secret put INVITE_CODE
```

Limits are variables in `wrangler.jsonc`: `WEEKLY_CAPACITY` (7), `PER_IP_DAILY` (2), `POW_BITS` (16),
`MAX_MAILBOXES` (25).

## 2. Run the app

```bash
cd app
flutter run -d linux        # or windows / macos
```

First start: enter your server URL (and invite code if you set one), press **Create my mailbox**.
Copy your link from **Today** and share it.

To ship a build with your server pre-filled (people then only press the button):

```bash
flutter build linux --dart-define=POSTBOX_SERVER=https://postbox.<you>.workers.dev
```

**Back up your key** (Settings → Backup key). It is the only way to read your letters on another
device or after a reinstall. Anyone who has it can read them, so keep it private.

## Develop

```bash
# server: typecheck + tests (real D1 via Miniflare)
cd server && npm run typecheck && npm test

# app: analyze + tests
cd app && flutter analyze && flutter test

# run everything locally
cd server && npm run dev                      # http://localhost:8787
cd app && flutter run -d linux --dart-define=POSTBOX_SERVER=http://localhost:8787

# end-to-end: website crypto → Worker → Dart app (needs `npm run dev` running)
cd app && POSTBOX_E2E_SERVER=http://localhost:8787 flutter test test/e2e_test.dart
```

CI (`.github/workflows/ci.yml`) runs the server and app checks. `deploy-server.yml` is a manual
deploy; it needs `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` repository secrets.

## Limits of this MVP

- **The server serves the website's JavaScript.** Whoever controls it could serve a page that reads
  letters before encryption. You run the server, so that's you. Don't point senders at a server you
  don't trust.
- **Metadata is visible to the server:** when letters arrive and open, counts, sender IPs.
  Letter length is hidden (all letters are padded to the same size).
- **Anyone with your link and many IP addresses can still use up the week's 7 slots**, slowly. The
  sending page is protected by per-client limits, a proof-of-work challenge and a strict CSP
  (`docs/PROTOCOL.md`), but there is no CAPTCHA. If a link leaks, pause the mailbox or make a new
  link in Settings.
- **The private key lives in a file** in the app's data folder (mode 600), not the OS keychain.
- The sending website needs a browser with WebCrypto X25519 (Chrome 133+, Firefox 130+, Safari 17+).
- No push notifications; the app checks on start, on focus, and every 5 minutes.
- Desktop only for now. The Flutter code has no desktop-only dependencies, so mobile should be
  `flutter create --platforms=android,ios .` away, but it is untested and the layout isn't adapted.

See `docs/DECISIONS.md` for design choices.
