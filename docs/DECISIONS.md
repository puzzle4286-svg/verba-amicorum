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
- **Invite code.** Optional `INVITE_CODE` secret so only people you hand the code to can create a
  mailbox on your Cloudflare account.
- **Proof of work instead of a CAPTCHA.** Turnstile needs the owner to create keys in the Cloudflare
  dashboard and hands visitor data to a third party. A hash puzzle plus per-client limits needs no
  setup. It slows scripts; it does not stop a determined attacker with many addresses.
- **Rate limits live in D1.** Free-tier friendly (a few writes per letter), no extra Cloudflare
  features needed. IPs are stored only as salted hashes, and expire.
- **Separate public link id.** The internal mailbox id never appears in a URL, so the link can be
  replaced without touching letters.
