import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { encryptLetter } from "./crypto-reference.js";
import dartLetter from "./fixtures/dart-letter.json";
import { prune } from "../src/security";
import {
  api,
  decryptLetter,
  freshIp,
  makeInvite,
  newRecipient,
  post,
  registerMailbox,
  resetDb,
  sendLetter,
} from "./helpers";

// Wednesday 2026-12-30 12:00 UTC
const START = Date.parse("2026-12-28T12:00:00Z"); // a Monday
const DAY = 86_400_000;
const db = () => (env as any).DB as D1Database;
const count = async (table: string) => (await db().prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>())!.n;
const err = async (r: Response) => ((await r.json()) as any).error;
const info = async (id: string) => (await (await api(`/api/m/${id}`)).json()) as any;
const status = async (token: string) => (await (await api("/api/me", { token })).json()) as any;

beforeEach(async () => {
  await resetDb();
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(START);
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe("invite codes", () => {
  it("creates a mailbox only with a valid code, and the code works once", async () => {
    const pk = (await newRecipient()).publicKey;
    const code = await makeInvite("QWER-TYUP-ASDF");

    expect(await err(await post("/api/mailboxes", { publicKey: pk }))).toBe("bad_invite_code");
    expect(await err(await post("/api/mailboxes", { publicKey: pk, inviteCode: "WRONG-WRONG-WRONG" }))).toBe("bad_invite_code");

    // Typed by a person: lower case, no dashes, spaces.
    const ok = await post("/api/mailboxes", { publicKey: pk, inviteCode: " qwer tyup asdf " });
    expect(ok.status).toBe(201);
    expect(((await ok.json()) as any).id).toMatch(/^[a-z0-9]{12}$/);
    // Kept as a record of when it was used, but the code itself is wiped.
    const used = await db().prepare("SELECT code, used_at FROM invites").first<any>();
    expect([used.code, used.used_at]).toEqual([null, START]);

    const again = await post("/api/mailboxes", { publicKey: pk, inviteCode: code });
    expect(again.status).toBe(403);
    expect(await count("mailboxes")).toBe(1);
  });

  it("rejects expired codes", async () => {
    const pk = (await newRecipient()).publicKey;
    const code = await makeInvite("OLDO-LDOL-DOLD", START - 1);
    expect(await err(await post("/api/mailboxes", { publicKey: pk, inviteCode: code }))).toBe("bad_invite_code");
  });

  it("rejects a malformed public key without spending the code", async () => {
    const code = await makeInvite();
    expect((await post("/api/mailboxes", { publicKey: "nope", inviteCode: code })).status).toBe(400);
    expect(await count("invites")).toBe(1);
  });

  it("limits guesses per client", async () => {
    const ip = freshIp();
    const pk = (await newRecipient()).publicKey;
    for (let i = 0; i < 5; i++) {
      expect((await post("/api/mailboxes", { publicKey: pk, inviteCode: "GUES-SGUE-SSXX" }, { ip })).status).toBe(403);
    }
    const r = await post("/api/mailboxes", { publicKey: pk, inviteCode: "GUES-SGUE-SSXX" }, { ip });
    expect(r.status).toBe(429);
    expect(r.headers.get("retry-after")).toBeTruthy();
  });
});

describe("the sending website's view", () => {
  it("shows the code's letter count for this week", async () => {
    const mb = await registerMailbox();
    expect(await info(mb.id)).toEqual({
      publicKey: mb.publicKey,
      paused: false,
      full: false,
      count: 0,
      capacity: 7,
      resetsAt: null,
      style: { appearance: "dark", accent: "teal", font: "gentium", bg: "oldPaper", ink: "auto" },
      turnstileSiteKey: "test-site-key",
    });
    await sendLetter(mb);
    await sendLetter(mb);
    expect((await info(mb.id)).count).toBe(2);
  });

  it("404s for unknown codes, and slows down people scanning for codes", async () => {
    const ip = freshIp();
    for (let i = 0; i < 20; i++) expect((await api("/api/m/doesnotexist", { ip })).status).toBe(404);
    expect((await api("/api/m/doesnotexist", { ip })).status).toBe(429);
    // Real codes still work for that person: only misses are counted.
    const mb = await registerMailbox();
    expect((await api(`/api/m/${mb.id}`, { ip })).status).toBe(200);
  });
});

describe("sending", () => {
  it("fills after 7 letters, then refuses until next Monday, when the count starts over", async () => {
    const mb = await registerMailbox();
    for (let i = 0; i < 7; i++) expect((await sendLetter(mb)).status).toBe(201);

    const eighth = await sendLetter(mb);
    expect(eighth.status).toBe(409);
    expect(await err(eighth)).toBe("mailbox_full");

    const full = await info(mb.id);
    expect(full).toMatchObject({ full: true, count: 7, capacity: 7, resetsAt: "2027-01-04T00:00:00.000Z" });

    vi.setSystemTime(Date.parse("2027-01-04T00:00:01Z"));
    expect(await info(mb.id)).toMatchObject({ full: false, count: 0 });
    expect((await sendLetter(mb)).status).toBe(201);
    expect((await info(mb.id)).count).toBe(1);
  });

  it("lets one guest send all 7 letters from the same address", async () => {
    const mb = await registerMailbox();
    const ip = freshIp();
    for (let i = 0; i < 7; i++) expect((await sendLetter(mb, `letter ${i}`, "", ip)).status).toBe(201);
  });

  it("lets a guest write to as many mailboxes as they like", async () => {
    const ip = freshIp();
    for (let i = 0; i < 12; i++) {
      const mb = await registerMailbox();
      expect((await sendLetter(mb, "hi", "", ip)).status).toBe(201);
    }
  });

  it("still stops a script firing off hundreds an hour", async () => {
    const ip = freshIp();
    const boxes = [];
    for (let i = 0; i < 9; i++) boxes.push(await registerMailbox());
    let sent = 0;
    for (let i = 0; i < 61; i++) {
      const r = await sendLetter(boxes[i % 9], "x", "", ip);
      if (r.status === 201) sent++;
      else expect(r.status).toBe(429);
    }
    expect(sent).toBe(60);
  });

  it("keeps mailboxes independent", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    for (let i = 0; i < 7; i++) await sendLetter(a);
    expect((await sendLetter(b)).status).toBe(201);
  });

  it("rejects badly formed letters and unknown mailboxes", async () => {
    const mb = await registerMailbox();
    const good = { ...(await encryptLetter(mb.publicKey, "hi", "")), captcha: "good-x" };
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, ct: "short" })).status).toBe(400);
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, v: 2 })).status).toBe(400);
    expect((await post(`/api/m/nosuchbox1/letters`, good)).status).toBe(404);
  });
});

describe("human check", () => {
  it("requires a valid Turnstile token, used once", async () => {
    const mb = await registerMailbox();
    const letter = await encryptLetter(mb.publicKey, "hi", "");

    expect(await err(await post(`/api/m/${mb.id}/letters`, letter))).toBe("bad_captcha");
    expect(await err(await post(`/api/m/${mb.id}/letters`, { ...letter, captcha: "bot-token-123" }))).toBe("bad_captcha");

    expect((await post(`/api/m/${mb.id}/letters`, { ...letter, captcha: "good-token-once" })).status).toBe(201);
    const replay = await post(`/api/m/${mb.id}/letters`, { ...letter, captcha: "good-token-once" });
    expect(await err(replay)).toBe("bad_captcha");
    expect(await count("letters")).toBe(1);
  });

  it("fails closed when Turnstile is not configured or unreachable", async () => {
    const mb = await registerMailbox();
    const e = env as any;
    e.TURNSTILE_SECRET = "";
    try {
      expect(await err(await sendLetter(mb))).toBe("captcha_not_configured");
    } finally {
      e.TURNSTILE_SECRET = "test-secret";
    }
    const outage = await sendLetter(mb, "hi", "", freshIp(), "outage-token-1");
    expect(outage.status).toBe(503);
    expect(await err(outage)).toBe("captcha_unavailable");
    expect(await count("letters")).toBe(0);
  });

  it("does not spend a token on a mailbox that is full or paused", async () => {
    const mb = await registerMailbox();
    await post("/api/me/pause", { paused: true }, { token: mb.token });
    expect((await sendLetter(mb)).status).toBe(423);
  });
});

describe("abuse protection", () => {
  it("refuses cross-site and non-JSON posts", async () => {
    const mb = await registerMailbox();
    const code = await makeInvite("CROS-SSIT-EXXX");
    const body = { publicKey: mb.publicKey, inviteCode: code };
    const cross = await post("/api/mailboxes", body, { headers: { origin: "https://evil.example" } });
    expect(cross.status).toBe(403);
    expect(await err(cross)).toBe("bad_origin");
    expect((await post("/api/mailboxes", body, { headers: { "content-type": "text/plain" } })).status).toBe(415);
    expect((await post("/api/mailboxes", body, { headers: { origin: "https://verba-amicorum.test" } })).status).toBe(201);
  });

  it("treats a whole IPv6 /64 as one client", async () => {
    const pk = (await newRecipient()).publicKey;
    const code = "NOPE-NOPE-NOPE";
    await post("/api/mailboxes", { publicKey: pk, inviteCode: code }, { ip: "2001:db8:1:2::1" });
    for (let i = 0; i < 4; i++) await post("/api/mailboxes", { publicKey: pk, inviteCode: code }, { ip: `2001:db8:1:2:${i}::9` });
    expect((await post("/api/mailboxes", { publicKey: pk, inviteCode: code }, { ip: "2001:db8:1:2:ffff::1" })).status).toBe(429);
  });

  it("sends hardening headers on API responses", async () => {
    const r = await api("/api/m/doesnotexist");
    expect(r.headers.get("cache-control")).toBe("no-store");
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
    expect(r.headers.get("referrer-policy")).toBe("no-referrer");
    expect(r.headers.get("content-security-policy")).toContain("default-src 'none'");
  });
});

describe("owner", () => {
  it("requires the token", async () => {
    expect((await api("/api/me")).status).toBe(401);
    expect((await api("/api/me", { token: "x".repeat(43) })).status).toBe(401);
  });

  const letters = async (token: string) => (((await (await api("/api/me/letters", { token })).json()) as any).letters as any[]);
  const today = () => Math.floor(Date.now() / DAY);

  it("keeps letters for the device to download, one day apiece in order, and the owner can decrypt", async () => {
    const rcpt = await newRecipient();
    const mb = await registerMailbox(0, rcpt.publicKey);
    await sendLetter(mb, "first", "Ann");
    await sendLetter(mb, "second", "");
    await sendLetter(mb, "third", "Cy");
    expect(await status(mb.token)).toEqual({ id: mb.id, paused: false, capacity: 7, weekCount: 3 });

    const got = await letters(mb.token);
    // Sent on a Monday: delivered the Monday after, one a day.
    expect(got.map((l) => l.revealDay)).toEqual([today() + 7, today() + 8, today() + 9]);
    expect(got.map((l) => l.openedAt)).toEqual([null, null, null]);
    expect(await Promise.all(got.map((l) => decryptLetter(rcpt, l)))).toEqual([
      { m: "first", n: "Ann" },
      { m: "second", n: "" },
      { m: "third", n: "Cy" },
    ]);
    // Asking again gives the same letters: nothing is used up by downloading.
    expect((await letters(mb.token)).map((l) => l.id)).toEqual(got.map((l) => l.id));
  });

  it("delivers every letter of a week in the week after, from Monday, whenever in the week it was sent", async () => {
    const mb = await registerMailbox();
    await sendLetter(mb, "a"); // Monday
    vi.setSystemTime(START + 3 * DAY);
    await sendLetter(mb, "b"); // Thursday
    vi.setSystemTime(START + 6 * DAY);
    await sendLetter(mb, "c"); // Sunday
    expect((await letters(mb.token)).map((l) => l.revealDay)).toEqual([today() - 6 + 7, today() - 6 + 8, today() - 6 + 9]);
  });

  it("a week ends at the owner's local midnight: Sunday night and Monday morning are different weeks", async () => {
    const mb = await registerMailbox(120); // UTC+2
    vi.setSystemTime(Date.parse("2027-01-03T21:30:00Z")); // 23:30 Sunday local
    await sendLetter(mb);
    vi.setSystemTime(Date.parse("2027-01-03T22:30:00Z")); // 00:30 Monday local
    await sendLetter(mb);
    const days = (await letters(mb.token)).map((l) => l.revealDay);
    const monday = Math.floor(Date.parse("2027-01-04T00:00:00Z") / DAY);
    expect(days).toEqual([monday, monday + 7]);
  });

  it("remembers which letters were opened, once, and only for the caller's own letters", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await sendLetter(a, "one");
    await sendLetter(a, "two");
    await sendLetter(b, "other");
    const [one, two] = await letters(a.token);
    const [theirs] = await letters(b.token);

    expect((await post("/api/me/opened", { ids: [one.id, theirs.id] }, { token: a.token })).status).toBe(200);
    let after = await letters(a.token);
    expect(after[0].openedAt).toBe(START);
    expect(after[1].openedAt).toBeNull();
    expect((await letters(b.token))[0].openedAt).toBeNull(); // not b's to mark from a

    vi.setSystemTime(START + DAY);
    await post("/api/me/opened", { ids: [one.id, two.id] }, { token: a.token });
    after = await letters(a.token);
    expect(after[0].openedAt).toBe(START); // the first time stays
    expect(after[1].openedAt).toBe(START + DAY);
    expect(await count("letters")).toBe(3); // opening deletes nothing

    expect((await post("/api/me/opened", { ids: "all" }, { token: a.token })).status).toBe(400);
    expect((await post("/api/me/opened", { ids: [one.id] })).status).toBe(401);
  });

  it("does not let someone else read the mailbox", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await sendLetter(a);
    expect(await letters(b.token)).toEqual([]);
  });

  it("works out each letter's day in the owner's time zone", async () => {
    const mb = await registerMailbox(120); // UTC+2
    vi.setSystemTime(Date.parse("2026-12-30T21:30:00Z")); // 23:30 local on the 30th
    await sendLetter(mb);
    vi.setSystemTime(Date.parse("2026-12-30T22:30:00Z")); // 00:30 local on the 31st
    await sendLetter(mb);
    const days = (await letters(mb.token)).map((l) => l.revealDay);
    expect(days[1]).toBe(days[0] + 1);
    expect(days[0]).toBe(Math.floor(Date.parse("2027-01-04T00:00:00Z") / DAY));
  });
});

describe("owner controls", () => {
  it("pauses and resumes the mailbox", async () => {
    const mb = await registerMailbox();
    const paused = await post("/api/me/pause", { paused: true }, { token: mb.token });
    expect(((await paused.json()) as any).paused).toBe(true);
    expect((await info(mb.id)).paused).toBe(true);
    const blocked = await sendLetter(mb);
    expect(blocked.status).toBe(423);
    expect(await err(blocked)).toBe("mailbox_paused");

    await post("/api/me/pause", { paused: false }, { token: mb.token });
    expect((await sendLetter(mb)).status).toBe(201);
    expect((await post("/api/me/pause", { paused: "yes" }, { token: mb.token })).status).toBe(400);
    expect((await post("/api/me/pause", { paused: true })).status).toBe(401);
  });

  it("makes a new code and link, keeping letters", async () => {
    const rcpt = await newRecipient();
    const mb = await registerMailbox(0, rcpt.publicKey);
    await sendLetter(mb, "kept", "");
    const rotated = (await (await post("/api/me/rotate-link", {}, { token: mb.token })).json()) as any;
    expect(rotated.id).toMatch(/^[a-z0-9]{12}$/);
    expect(rotated.id).not.toBe(mb.id);

    expect((await api(`/api/m/${mb.id}`)).status).toBe(404);
    expect((await sendLetter(mb)).status).toBe(404);
    expect((await api(`/api/m/${rotated.id}`)).status).toBe(200);
    expect(await status(mb.token)).toMatchObject({ id: rotated.id });
    const kept = (((await (await api("/api/me/letters", { token: mb.token })).json()) as any).letters as any[])[0];
    expect(await decryptLetter(rcpt, kept)).toEqual({ m: "kept", n: "" });
  });

  it("clears the letters on the server, starts the week's count over and keeps the code", async () => {
    const mb = await registerMailbox();
    for (let i = 0; i < 3; i++) await sendLetter(mb);
    expect((await post("/api/me/clear-letters", {}, { token: mb.token })).status).toBe(200);
    expect(await count("letters")).toBe(0);
    expect(await status(mb.token)).toMatchObject({ id: mb.id, weekCount: 0 });
    expect((await post("/api/me/clear-letters", {})).status).toBe(401);
  });

  it("resets the mailbox: every letter is deleted and the code changes", async () => {
    const mb = await registerMailbox();
    for (let i = 0; i < 3; i++) await sendLetter(mb);
    expect(await count("letters")).toBe(3);

    const reset = (await (await post("/api/me/reset", {}, { token: mb.token })).json()) as any;
    expect(reset.id).not.toBe(mb.id);
    expect(await count("letters")).toBe(0);
    expect(await status(mb.token)).toMatchObject({ id: reset.id, weekCount: 0 });
    expect((await api(`/api/m/${mb.id}`)).status).toBe(404);
    expect((await info(reset.id)).count).toBe(0);
    await sendLetter({ id: reset.id, publicKey: mb.publicKey });
    expect(((await (await api("/api/me/letters", { token: mb.token })).json()) as any).letters[0].revealDay).toBe(Math.floor(Date.now() / DAY) + 7);
  });
});

describe("the server owner's overview", () => {
  const admin = (path: string, init: RequestInit & { ip?: string } = {}, token = "test-admin-token") =>
    api(`/api/admin${path}`, { ...init, headers: { "content-type": "application/json", authorization: `Bearer ${token}` } });

  it("lists mailboxes with last seen and encrypted letters, and shows no text", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await sendLetter(a, "a secret message", "Sam");
    expect(((await (await admin("/mailboxes")).json()) as any).mailboxes.find((m: any) => m.lastSeenAt)).toBeUndefined();

    await api("/api/me", { token: a.token }); // the app checks in
    const res = await admin("/mailboxes");
    expect(res.status).toBe(200);
    const body = await res.text();
    expect(body).not.toContain("a secret message");
    expect(body).not.toContain(a.token);
    const boxes = (JSON.parse(body) as any).mailboxes;
    expect(boxes).toHaveLength(2);
    expect(boxes[0].lastSeenAt).toBe(START); // most recently seen first
    expect(boxes[0].letters).toHaveLength(1);
    expect(boxes[0].letters[0].encrypted).toMatch(/characters\)$/);
    expect(boxes[1].lastSeenAt).toBeNull(); // never checked in
    void b;
  });

  it("deletes a mailbox with its letters", async () => {
    const a = await registerMailbox();
    await sendLetter(a);
    const [box] = ((await (await admin("/mailboxes")).json()) as any).mailboxes;
    expect((await admin(`/mailboxes/${box.id}`, { method: "DELETE" })).status).toBe(200);
    expect(await count("mailboxes")).toBe(0);
    expect(await count("letters")).toBe(0);
    expect((await api("/api/me", { token: a.token })).status).toBe(401);
    expect((await admin(`/mailboxes/${box.id}`, { method: "DELETE" })).status).toBe(404);
  });

  it("needs the admin token, and refuses guessing", async () => {
    expect((await admin("/mailboxes", {}, "wrong")).status).toBe(401);
    expect((await api("/api/admin/mailboxes")).status).toBe(401);
    const a = await registerMailbox();
    expect((await admin("/mailboxes", {}, a.token)).status).toBe(401); // an owner's token is not an admin token
    const ip = "198.51.100.77";
    for (let i = 0; i < 12; i++) await admin("/mailboxes", { ip }, "guess");
    expect((await admin("/mailboxes", { ip }, "test-admin-token")).status).toBe(429);
  });

  it("makes invite codes that work once, and shows given-out and used state", async () => {
    const made = await admin("/invites", { method: "POST", body: JSON.stringify({ count: 2, days: 10 }) });
    expect(made.status).toBe(201);
    const { codes } = (await made.json()) as { codes: string[] };
    expect(codes).toHaveLength(2);
    expect(codes[0]).toMatch(/^[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$/);

    const list = async () => ((await (await admin("/invites")).json()) as any).invites;
    let [first, second] = await list();
    expect([first.givenOut, first.usedAt, second.expiresAt]).toEqual([false, null, START + 10 * DAY]);
    expect(codes).toContain(first.code);

    // Mark one as given out, and back.
    await admin(`/invites/${first.id}/given`, { method: "POST", body: JSON.stringify({ givenOut: true }) });
    expect((await list()).find((i: any) => i.id === first.id).givenOut).toBe(true);
    expect((await admin(`/invites/${first.id}/given`, { method: "POST", body: JSON.stringify({ givenOut: "x" }) })).status).toBe(400);

    // Using it in the app activates it: the code disappears, the date stays.
    vi.setSystemTime(START + DAY);
    const pk = (await newRecipient()).publicKey;
    expect((await post("/api/mailboxes", { publicKey: pk, inviteCode: first.code })).status).toBe(201);
    const after = (await list()).find((i: any) => i.id === first.id);
    expect([after.code, after.usedAt]).toEqual([null, START + DAY]);
    expect((await post("/api/mailboxes", { publicKey: pk, inviteCode: first.code })).status).toBe(403);

    // Deleting one revokes it.
    expect((await admin(`/invites/${second.id}`, { method: "DELETE" })).status).toBe(200);
    expect(await post("/api/mailboxes", { publicKey: pk, inviteCode: second.code }).then(err)).toBe("bad_invite_code");
    expect((await admin(`/invites/${second.id}`, { method: "DELETE" })).status).toBe(404);
    expect((await admin("/invites", {}, "wrong")).status).toBe(401);
  });

  it("does not count correct requests toward the guess limit", async () => {
    const ip = "198.51.100.78";
    for (let i = 0; i < 25; i++) expect((await admin("/mailboxes", { ip })).status).toBe(200);
  });

  it("checks in at most every ten minutes", async () => {
    const a = await registerMailbox();
    await api("/api/me", { token: a.token });
    vi.setSystemTime(START + 5 * 60_000);
    await api("/api/me", { token: a.token });
    const seen = async () => (await db().prepare("SELECT last_seen_at AS t FROM mailboxes").first<{ t: number }>())!.t;
    expect(await seen()).toBe(START);
    vi.setSystemTime(START + 11 * 60_000);
    await api("/api/me", { token: a.token });
    expect(await seen()).toBe(START + 11 * 60_000);
  });
});

describe("a week's slots", () => {
  it("takes all 7 whatever the day, each delivered on its own day next week", async () => {
    vi.setSystemTime(START + 5 * DAY); // Saturday
    const mb = await registerMailbox();
    const info = async () => (await (await api(`/api/m/${mb.id}`)).json()) as any;
    expect((await info()).capacity).toBe(7);
    for (let i = 0; i < 7; i++) expect((await sendLetter(mb, `l${i}`, "", `203.0.113.${i + 1}`)).status).toBe(201);
    expect((await sendLetter(mb, "one too many", "", "203.0.113.9")).status).toBe(409);
    const i = await info();
    expect([i.full, i.count, i.capacity]).toEqual([true, 7, 7]);

    const days = ((await (await api("/api/me/letters", { token: mb.token })).json()) as any).letters.map((l: any) => l.revealDay);
    const monday = Math.floor(Date.parse("2027-01-04T00:00:00Z") / DAY);
    expect(days).toEqual([0, 1, 2, 3, 4, 5, 6].map((k) => monday + k));
  });
});

describe("keeping nothing we don't need", () => {
  it("keeps a letter through the week after it arrives, then deletes it; also expired invites and stale counters", async () => {
    const mb = await registerMailbox();
    await sendLetter(mb);
    await makeInvite("STAL-EINV-ITEX", START + DAY); // valid now, expires tomorrow
    expect(await count("letters")).toBe(1);

    vi.setSystemTime(START + 12 * DAY); // Saturday of the next week
    await prune(env as any, Date.now());
    expect(await count("letters")).toBe(1); // still within "this week and the next"
    const unused = await db().prepare("SELECT COUNT(*) AS n FROM invites WHERE used_at IS NULL").first<{ n: number }>();
    expect(unused!.n).toBe(0); // expired (the used one stays, as dates only)
    expect(await count("rate_limits")).toBe(0);

    vi.setSystemTime(START + 14 * DAY); // Monday, two weeks on
    await prune(env as any, Date.now());
    expect(await count("letters")).toBe(0);
  });

  it("deletes a mailbox nobody has used for six months, and keeps one that checked in", async () => {
    const idle = await registerMailbox();
    const active = await registerMailbox();
    await sendLetter(idle);
    vi.setSystemTime(START + 150 * DAY);
    await api("/api/me", { token: active.token }); // the app checks in
    vi.setSystemTime(START + 190 * DAY);
    await prune(env as any, Date.now());
    expect(await count("mailboxes")).toBe(1);
    expect(await count("letters")).toBe(0);
    expect((await api("/api/me", { token: active.token })).status).toBe(200);
    expect((await api("/api/me", { token: idle.token })).status).toBe(401);
  });

  it("opening a letter does not delete it", async () => {
    const mb = await registerMailbox();
    await sendLetter(mb);
    const [l] = ((await (await api("/api/me/letters", { token: mb.token })).json()) as any).letters;
    await post("/api/me/opened", { ids: [l.id] }, { token: mb.token });
    vi.setSystemTime(START + 5 * DAY);
    await prune(env as any, Date.now());
    expect(await count("letters")).toBe(1);
  });

  it("holds no raw IP addresses", async () => {
    const mb = await registerMailbox();
    await sendLetter(mb, "hi", "", "203.0.113.77");
    const rows = await db().prepare("SELECT key FROM rate_limits").all<{ key: string }>();
    expect(JSON.stringify(rows.results)).not.toContain("203.0.113.77");
  });
});

describe("the owner's style", () => {
  const look = { appearance: "light", accent: "rose", font: "typewriter", bg: "ocean" };

  it("starts as the app defaults and shows what the owner sets on the sending page", async () => {
    const { id, token } = await registerMailbox();
    expect((await info(id)).style).toEqual({ appearance: "dark", accent: "teal", font: "gentium", bg: "oldPaper", ink: "auto" });
    expect((await post("/api/me/style", look, { token })).status).toBe(200);
    expect((await info(id)).style).toEqual({ ...look, ink: "auto" });
    expect((await post("/api/me/style", { ...look, ink: "accent" }, { token })).status).toBe(200);
    expect((await info(id)).style.ink).toBe("accent");
    expect(await err(await post("/api/me/style", { ...look, ink: "pink" }, { token }))).toBe("bad_style");
    await post("/api/me/style", look, { token });
  });

  it("only accepts known names, and only from the owner", async () => {
    const { id, token } = await registerMailbox();
    for (const bad of [{ ...look, font: "Comic Sans" }, { ...look, bg: "<script>" }, { appearance: "dark" }, {}]) {
      expect(await err(await post("/api/me/style", bad, { token }))).toBe("bad_style");
    }
    expect((await post("/api/me/style", look)).status).toBe(401);
    expect((await info(id)).style.font).toBe("gentium");
  });

  it("keeps styles per mailbox", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await post("/api/me/style", look, { token: a.token });
    expect((await info(b.id)).style.bg).toBe("oldPaper");
  });
});

describe("letters written by the Flutter website", () => {
  it("are accepted by the server and read by the browser-independent reference decryptor", async () => {
    // test/fixtures/dart-letter.json: written by the Dart crypto code (app/test/crypto_test.dart).
    const { privateKey, publicKey, message, name, letter } = dartLetter;
    const key = await crypto.subtle.importKey(
      "jwk",
      { kty: "OKP", crv: "X25519", d: privateKey, x: publicKey },
      { name: "X25519" },
      false,
      ["deriveBits"],
    );
    expect(await decryptLetter({ privateKey: key, publicKey }, letter)).toEqual({ m: message, n: name });

    const mb = await registerMailbox(0, publicKey);
    const r = await post(`/api/m/${mb.id}/letters`, { ...letter, captcha: "good-token-dart" });
    expect(r.status).toBe(201);
  });
});
