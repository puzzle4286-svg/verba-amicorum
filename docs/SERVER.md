# Running your own server

Free-tier Cloudflare Worker + D1. You need a Cloudflare account (email verified), Node 22+ and Flutter
(the sending website is a Flutter web app that `npm run deploy` builds first).

```bash
cd server
npm install
npx wrangler login
npx wrangler d1 create verba-amicorum
```

Put the printed `database_id` in `server/wrangler.jsonc` (answer **n** if Wrangler offers to edit the
file; the binding is already there). Then:

```bash
npm run migrate:remote
```

**Human check (Cloudflare Turnstile, free).** Create a widget for your site's domain, put its public
site key in `TURNSTILE_SITE_KEY` in `wrangler.jsonc`, and store the secret:

```bash
npx cf auth login
npx cf turnstile widgets create --body '{"name":"Verba Amicorum","domains":["verba-amicorum.<you>.workers.dev"],"mode":"managed"}'
npx wrangler secret put TURNSTILE_SECRET     # paste the "secret" from the output
npm run deploy
```

Letters are refused until the secret is set. `deploy` prints your URL. To build the Linux app against
your server, set the repository variable `VERBA_SERVER` to it.

## Invite codes

Nobody can create a mailbox without a one-time code from you:

```bash
cd server
npm run invite                  # one code, valid 30 days
npm run invite -- 5 --days 7    # five codes, valid 7 days
```

The code is printed once; the server stores only a hash. It works exactly once. Send it to the person
with the server address; they enter both on the app's first screen.

**Why strangers cannot make mailboxes.** A code must be in your database, unused and not expired. Codes
only get there through `npm run invite`, which needs your Cloudflare login, so keep that private. A code
is 12 random characters (about 60 bits) and each visitor gets 5 wrong tries a day, so guessing is
hopeless. Publishing this repository changes nothing: no code or secret is in it. Cancel codes you have
not handed out yet with:

```bash
cd server && npx wrangler d1 execute verba-amicorum --remote --command "DELETE FROM invites"
```

Mailboxes that already exist are not affected.

## What the server keeps

Only what it needs, and nothing longer:

- A letter, encrypted, from when it arrives until the end of the following week (7 to 14 days), whether
  or not you opened it. Your devices download it meanwhile. Then a daily job deletes it.
- On your mailbox row: public key, hashed token, code, the week's letter count, the day the last letter
  opens, and your look (theme, accent, font, background). No sender names, no text, no history.
- Invite codes: readable until used, then only their dates (see the admin page below). Rate-limit counters keyed by a salted hash of the
  visitor's IP, deleted within two days. A daily job cleans up.

## Overview of mailboxes (admin page)

`https://<your-site>/admin` lists every mailbox: when its app last checked in, which are inactive
(not seen for 14 days), how many letters it holds, and each letter as encrypted text. You never see
a message: only the mailbox's owner has the key. There is a delete button per mailbox (its letters go
with it). It needs a secret that only you have:

```bash
cd server
head -c 32 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=\n' > .admin-token   # git-ignored
npx wrangler secret put ADMIN_TOKEN < .admin-token
```

Paste the token from `.admin-token` into the page. Without the secret the page's API does not exist.

### Invite codes on the admin page

The admin page makes invite codes, lists them, and lets you mark each as given out (your own note; the
server does not check it). An unused code is stored readable so it can be shown; when it is used the code
is wiped and only the dates stay (made, activated). Unused codes are deleted a week after they expire,
used ones after half a year. Unused codes are deleted when they expire. `npm run invite` makes codes the same way.

## Automatic cleanup

A daily job deletes: expired unused invite codes, rate-limit counters, letters past their week, and any
mailbox whose app has not checked in for 6 months (`INACTIVE_DAYS`), with its letters. When the app finds its
mailbox gone (HTTP 401), it says so and offers to set up a new one, keeping the letters it already showed.
