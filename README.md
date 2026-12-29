# Verba Amicorum

*Pauca verba, cara.* Few words, from friends. 千里鹅毛.

A private mailbox. You install a desktop app and get a **code** (and a link). Anyone with the code can
leave you a short letter, 50 characters plus an optional 15-character name. Letters are encrypted in the
sender's browser, so only your app can read them. You open **one letter a day**, and a mailbox takes at
most **7 letters a week**; after that it is full until Monday and the website says so.

```
sender's browser ──encrypts──▶ Cloudflare Worker + D1 ◀──fetches── Flutter desktop app
 (server/public)               (server/src, holds ciphertext       (app/, holds the key and
                                until you open it)                  your opened letters)
```

## Features

**For people writing letters (website, no account)**
- Type the recipient's code on the home page, or follow their link.
- Encrypted in the browser (X25519 + AES-256-GCM) before it is sent. The server never sees the text.
- Cloudflare Turnstile human check, per-visitor limits, and a weekly cap keep bots and spam out.
- Shows how full the mailbox is this week, and asks you to come back next week when it is full.
- Dressed in the recipient's look: the website uses the theme, accent colour, letter font and letter
  background the owner picked in the app. Visitors can't change it.

**For the owner (desktop app)**
- One letter a day. Today's letter and the week's progress sit together on the home screen, with every
  past letter listed underneath, newest first.
- Make the letters yours: 7 bundled fonts and 8 painted backgrounds (old paper, caramel paper, ocean,
  green grass, sunset, midnight, blossom, slate). When you close the app, a changed look is sent to the
  server so your sending page matches it.
- Themes: Light / Dark / Black, Flat / Neon / Grayscale, 14 accent colours.
- Pause the mailbox, get a new code and link (letters are kept), or reset it (every letter deleted).
- Back up your key to restore the mailbox on another computer.
- **Export** all letters and settings to a CSV file.
- **Updates** itself from GitHub Releases, keeping all your data.
- Opened letters are stored only on your computer; the server deletes its copy once the app has saved it.

**For the person running the server**
- Free-tier Cloudflare Worker + D1. One-time invite codes decide who may create a mailbox.

## Install (Linux)

Needs 64-bit Linux with GTK 3 (any current desktop distribution). No root needed.

**1. Download and install**

```bash
cd ~/Downloads
curl -fLO https://github.com/puzzle4286-svg/verba-amicorum/releases/latest/download/verba-amicorum-linux-x64.tar.gz
curl -fLO https://github.com/puzzle4286-svg/verba-amicorum/releases/latest/download/verba-amicorum-linux-x64.tar.gz.sha256
sha256sum -c verba-amicorum-linux-x64.tar.gz.sha256
tar -xzf verba-amicorum-linux-x64.tar.gz
cd verba-amicorum && ./install.sh
```

This puts the app in `~/.local/share/verba-amicorum`, adds **Verba Amicorum** to your app menu and Desktop, and a
`verba-amicorum` command. If the Desktop icon will not start, right-click it and choose "Allow Launching".

**2. First start.** Enter the server address and the one-time **invite code** from whoever runs the server,
then **Create my mailbox**. Share your code from **Settings > Mailbox**. Copy your **backup key** from
**Settings > Backup and data** and keep it somewhere safe.

**Build from source instead** (needs [Flutter](https://docs.flutter.dev/get-started/install/linux) 3.44):

```bash
git clone https://github.com/puzzle4286-svg/verba-amicorum.git && cd verba-amicorum
scripts/install-linux.sh release https://your-server.workers.dev
```

## Update

The app checks GitHub for a newer version every time it starts (and on **Settings > Updates**).
Only the version lookup is sent, nothing about you. When one exists, a banner offers **Update now**: it downloads the release, verifies its SHA-256 checksum,
swaps the program in and restarts. Your letters, key and settings live in a separate folder
(`~/.local/share/dev.verba.amicorum`), so they are never touched. The previous version is kept until
the next start, then removed.

Only a copy made by `install.sh` updates itself. You can also just run the new `install.sh` yourself;
it replaces the program and keeps your data.

## Export your data

**Settings > Backup and data > Export to CSV** saves `verba-amicorum-export-YYYY-MM-DD.csv` in your Downloads
folder: your settings, then every opened letter (date, sender, message). It never contains your keys.
Text that would run as a spreadsheet formula is saved as plain text.

## Uninstall

```bash
~/.local/share/verba-amicorum/uninstall.sh            # removes the app, KEEPS your letters and settings
~/.local/share/verba-amicorum/uninstall.sh --purge    # removes the app AND all your data (asks first)
```

If the folder is already gone, download the release and run `./uninstall.sh` from it. By hand:
`rm -rf ~/.local/share/verba-amicorum ~/.local/share/applications/verba-amicorum.desktop "$HOME/Desktop/Verba Amicorum.desktop" ~/.local/bin/verba-amicorum`,
and for the data, `rm -rf ~/.local/share/dev.verba.amicorum`. Deleting the data cannot be undone: export
first if you want a copy. Your mailbox on the server stays until you reset it or it is reset by the admin.

## Run your own server (Cloudflare free tier)

You need a Cloudflare account (email verified) and Node 22+.

```bash
cd server
npm install
npx wrangler login
npx wrangler d1 create verba-amicorum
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
npx cf turnstile widgets create --body '{"name":"Verba Amicorum","domains":["verba-amicorum.<you>.workers.dev"],"mode":"managed"}'
npx wrangler secret put TURNSTILE_SECRET     # paste the "secret" from the output
```

Letters are refused until the secret is set. Then deploy:

```bash
npm run deploy
```

`npm run deploy` builds the sending website (a Flutter web app, `app/lib/web_main.dart`) into
`server/public` first, so Flutter must be installed. It prints your URL, e.g. `https://verba-amicorum.<you>.workers.dev`.

### Give someone access (admin)

```bash
cd server
npm run invite                  # one code, valid 30 days
npm run invite -- 5 --days 7    # five codes, valid 7 days
```

The code is printed once; the server stores only a hash. It works exactly once and is then deleted.
Send it to the person together with the server address. They paste both on the app's first screen.

**Why strangers cannot make mailboxes.** Creating one needs a code that is in your database, unused and
not expired. Codes only get there through `npm run invite`, which needs your Cloudflare login (Wrangler),
so keep that login private. The code is 12 random characters (about 60 bits) and each visitor gets 5
wrong tries a day, so guessing is hopeless. Publishing this repository changes nothing: no code or secret
is in it, only the hashes in your own database count. Codes you made but have not handed out yet can be
cancelled any time:

```bash
cd server && npx wrangler d1 execute verba-amicorum --remote --command "DELETE FROM invites"
```

Already-created mailboxes are not affected.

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
cd server && npx wrangler d1 migrations apply verba-amicorum --local
cd server && npm run dev
cd server && npm run invite -- 1 --local        # a code for the local database
cd app && flutter run -d linux --dart-define=VERBA_SERVER=http://localhost:8787

# a Dev app with an offline demo mailbox and sample letters (never touches real data)
scripts/install-linux.sh dev

# end-to-end: invite, letter crypto, Worker, Dart app (needs `npm run dev` running)
cd app && VERBA_E2E_SERVER=http://localhost:8787 flutter test test/e2e_test.dart
```

**Publish a release** (this is what the in-app updater downloads): raise `version:` in `app/pubspec.yaml`
and `appVersion` in `app/lib/core/version.dart`, commit, then `git tag v0.3.0 && git push origin v0.3.0`.
`.github/workflows/release.yml` builds the Linux package and its checksum. Set the repository variable
`VERBA_SERVER` to your Worker URL so the build points at your server.

CI (`.github/workflows/ci.yml`) runs the server and app checks and builds the website. `deploy-server.yml` is a manual deploy;
it needs `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` repository secrets.

## Limits of this MVP

- **The server serves the website's code.** Whoever controls it could serve a page that reads
  letters before encryption. You run the server, so that's you.
- **Metadata is visible to the server:** when letters arrive and open, counts, and (briefly, hashed) visitor
  addresses. Letter length is hidden (all letters are padded to the same size).
- **A determined attacker with your code and many addresses can still fill a week's 7 slots**, slowly.
  Turnstile, per-address limits and the strict CSP make that costly; pause the mailbox or get a new code
  if it happens. See `docs/PROTOCOL.md`.
- **Opened letters exist only on the device that opened them.** Lose the device, lose them.
- **The private key lives in a file** in the app's data folder (mode 600), not the OS keychain.
- The sending website is a Flutter web app, so it is a few MB to load. It loads no outside fonts, so an
  emoji typed into the message box may show as an empty square on screen (the letter itself is fine).
- No push notifications; the app checks on start, on focus, and every 5 minutes.
- Updates are checked against the checksum published next to the release on GitHub, so they are as trustworthy as that repository.
- Linux is the tested desktop platform; the app is Flutter, so Windows and macOS builds are possible but untested and have no self-update.

See `docs/DECISIONS.md` for design choices.

## License

GPL-3.0-or-later. Free to use, study, change and share, and it stays free: anything built from it must
be released under the same terms. See [LICENSE](LICENSE).
