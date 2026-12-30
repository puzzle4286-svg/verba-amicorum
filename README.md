# Verba Amicorum

**Words from friends.** A private mailbox for a few words at a time. You get a code; friends type it on a
website and leave you a short letter (150 characters, plus an optional 15-character name). Letters are
encrypted in their browser, so only your app can read them. You open **one letter a day**, and a mailbox
takes at most **7 a week**; after that the website asks people to come back on Monday. Letters sent in a week arrive the week after, one a day from Monday.

```
sender's browser ──encrypts──▶ Cloudflare Worker + D1 ◀──fetches── Flutter desktop app
 (Flutter web)                  (holds ciphertext until             (holds your key and
                                 you open it)                        your opened letters)
```

## Features

- End-to-end encrypted (X25519 + AES-256-GCM). The server never sees a letter's text.
- The sending page wears your look: theme, accent colour, letter font and background, set in the app.
- 7 letter fonts, 8 painted backgrounds, Light / Dark / Black, 14 accents.
- Human check (Cloudflare Turnstile), per-visitor limits and invite-only mailboxes keep spam out.
- Pause the mailbox, get a new code (letters are kept), or reset it.
- Letters stay on the server through the week after they arrive. Each device downloads all of them (even
  ones for later days) and opens one a day, so open every device once a week and none misses a letter.
- Back up your key to restore on another computer. Export your letters to CSV and import them elsewhere.
- Updates itself from GitHub Releases and keeps your data.

## Install (Linux)

```bash
curl -fsSL https://github.com/puzzle4286-svg/verba-amicorum/releases/latest/download/install.sh | bash
```

Installs for your user into `~/.local/share/verba-amicorum` with an app menu entry. Run it again, or press
**Update** in the app, to update. Remove it (your letters stay):

```bash
bash ~/.local/share/verba-amicorum/install.sh --uninstall           # add --purge to delete your data too
```

On first start, enter the one-time **invite code** from whoever runs the server (the release build already
knows the server; **Use a different server** changes it), then share your code from **Settings > Mailbox** and copy your **backup key** from **Settings > Backup and
data**. Windows and macOS builds are possible (it is Flutter) but untested and do not self-update.

## Run your own server

Free Cloudflare tier. Setup, invite codes and what the server stores: [docs/SERVER.md](docs/SERVER.md).

## Develop

```bash
cd server && npm run typecheck && npm test       # Worker tests (D1 via Miniflare, Turnstile faked)
cd app && flutter analyze && flutter test        # app and website tests
cd server && cp .dev.vars.example .dev.vars && npm run dev     # everything locally
cd server && npm run invite -- 1 --local          # an invite for the local server
cd app && flutter run -d linux --dart-define=VERBA_SERVER=http://localhost:8787
scripts/install-linux.sh dev                      # a Dev app with an offline demo mailbox
```

**Release:** raise `version:` in `app/pubspec.yaml` and `appVersion` in `app/lib/core/version.dart`, commit,
then `git tag vX.Y.Z && git push origin vX.Y.Z`. The workflow publishes the Linux build, its checksum and
`install.sh`. Design notes: [docs/DECISIONS.md](docs/DECISIONS.md), protocol: [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Privacy

What is collected, and nothing else. There are no accounts with email or phone, no cookies, no analytics, no ads, no outside fonts.

**A guest who writes a letter**
- The message and name are encrypted in their browser before they leave it; the server never sees the text.
- Their IP address is used for rate limits only, as a salted hash (IPv6 grouped by /64) with counters, deleted within two days. It is not kept with the letter.
- Cloudflare Turnstile (the human check) gets the guest's IP and browser details, under [Cloudflare's privacy policy](https://www.cloudflare.com/privacypolicy/). Nothing else on the site loads from other hosts.

**The server keeps, per mailbox**
- The public key, a hash of the secret token, the recipient code, the owner's time zone as an offset (like `+60` minutes, no place name), and when the app last checked in.
- The look you chose (theme, accent, font, background), shown on your sending page.
- Counters: letters this week, and which day the next letter shows.
- Each letter, encrypted, with when it arrived and when it was shown. Deleted by the end of the week after it arrived (7 to 14 days).
- Invite codes: the code until it is used, then only when it was made, given out and used. A code nobody uses is deleted when it expires.
- A mailbox whose app has not checked in for 6 months is deleted automatically, letters included. The app then tells its owner that the mailbox was removed (it keeps the letters already shown) and offers to set up a new one with a new invite code. The server owner can also delete a mailbox, which looks the same to the app.

The server does **not** keep names, emails, message text, sender names, or sender IP addresses. Because the server is on Cloudflare, Cloudflare sees every request to it as the host does (IP address, time, URL), like any hosted website. The server owner can see, on a private admin page, which mailboxes exist, when each was last used, and letters as encrypted text; never the text itself.

**The app on your computer**
- Keeps your private key, token, settings and every letter you have been shown, in its data folder. Nothing is sent to anyone else.
- Talks to your server (letters, your time zone offset, which letters were shown, your look) and to GitHub to check for a new version (GitHub sees your IP). No telemetry.
- The backup key and CSV export stay on your device unless you move them. The CSV never contains keys.

## Limits

- The server serves the website's code, so whoever runs it could alter the page. You run it, so that is you.
- The server sees metadata: when letters arrive and open, and counts. Letter length is hidden.
- Someone with your code and many addresses can still slowly fill a week's slots. Pause the mailbox or
  get a new code if that happens.
- Letters older than the server's one to two weeks live only on the devices that downloaded them: export to CSV to move or keep them. The private key is a file in the app's data folder.
- Emoji typed on the website may show as empty squares while typing (no outside fonts are loaded); the
  letter itself is fine.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
