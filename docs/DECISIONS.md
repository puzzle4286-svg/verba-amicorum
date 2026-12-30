# Decisions

Deviations from the house UI guide and other choices worth remembering.

- **Bottom navigation on desktop.** The guide's layout is kept (Today / Letters / Settings) with
  content capped at 640 px, so the app looks the same everywhere.
- **About text.** The guide says "All data is stored only on this device". Here letters live
  encrypted on the user's server, so the text says they are encrypted and only this device reads them.
- **No launcher icons yet.** Flat/Neon/Grayscale icon sets are not made; desktop MVP only.
- **Key storage.** The private key and token sit in a JSON file in the app support folder
  (mode 600 on Linux/macOS), not the OS keychain. Simple and works everywhere; a backup key is
  copied from Settings.
- **X25519 over RSA.** A letter is up to 65 characters (260 bytes in UTF-8): too big for RSA-OAEP
  2048, so it is hybrid encryption. Needs WebCrypto X25519 (Chrome 133+, Firefox 130+, Safari 17+).
- **One Worker for site and API.** Same origin, no CORS, one deploy.
- **D1, not KV.** The weekly cap and daily limit need atomic counting; KV is eventually consistent.
- **Invite codes.** One-time codes made by the admin decide who can create a mailbox on your
  Cloudflare account.
- **Turnstile for the human check.** Free, privacy-friendly, and on the same Cloudflare account. The site
  key is public config; the secret is a Worker secret. An earlier hash-puzzle version was removed: it
  slowed scripts but proved nothing about humans.
- **Rate limits live in D1.** Free-tier friendly (a few writes per letter), no extra Cloudflare features
  needed. IPs are stored only as salted hashes, and expire.
- **Separate public link id.** The internal mailbox id never appears in a URL, so the link can be
  replaced without touching letters.
- **The recipient code is the link id.** One identifier in two forms (a short typed code and a URL), so
  guests can type it. 12 characters from a 31-letter alphabet (about 59 bits); wrong guesses are rate limited.
- **Letters stay on the server through the week after they arrive.** Opening deletes nothing. Every device
  downloads all the letters it lacks (future days included) and decrypts them locally, so opening each
  device once a week is enough. One-a-day is enforced by the app using a `revealDay` the server assigns
  to each letter: letters sent in week N are delivered in week N+1, one per day from Monday, so a
  week's batch is complete once the week ends and Mondays are never empty. The app asks the server at
  most once a day, and only while it has no letter for today. Trade-off: the server holds ciphertext for 7 to 14 days, and
  opened letters older than that live only on the devices that downloaded them (CSV export/import moves them).
- **Week count on the mailbox row.** So letters can be deleted without losing the weekly cap or the
  one-a-day limit.
- **One-time invites, readable until used.** The admin is the gatekeeper for the free tier. Unused codes are
  stored readable so the admin page can list and hand them out (a leaked database would reveal unused codes,
  which only create an empty mailbox); the server checks a hash, and wipes the code when it is used.
- **Updates from GitHub Releases, in place.** The app downloads the release tarball, checks its SHA-256
  against the file published next to it, and swaps the install folder by renaming. User data lives in the
  app's data folder (`dev.verba.amicorum`), so an update never touches it. Only copies made by the install
  script (they carry a marker file) update themselves, never a source checkout or the Dev app. The app id
  must never change, or the data folder (and every user's letters) would move.
- **CSV export neutralises formulas.** Letters come from strangers; cells starting with `= + - @` are
  prefixed with `'` so a spreadsheet shows them as text. Keys and tokens are never exported.
