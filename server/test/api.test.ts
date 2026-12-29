import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { encryptLetter } from "../public/crypto.js";
import { leadingZeroBits } from "../public/pow.js";
import { api, decryptLetter, freshIp, newRecipient, post, registerMailbox, resetDb, sendLetter } from "./helpers";

// Wednesday 2026-12-30 12:00 UTC
const START = Date.parse("2026-12-30T12:00:00Z");
const DAY = 86_400_000;

beforeEach(async () => {
  await resetDb();
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(START);
});
afterEach(() => vi.useRealTimers());

const err = async (r: Response) => ((await r.json()) as any).error;

describe("mailboxes", () => {
  it("rejects a malformed public key", async () => {
    expect((await post("/api/mailboxes", { publicKey: "nope" })).status).toBe(400);
  });

  it("serves the public key and open status", async () => {
    const mb = await registerMailbox();
    const r = await api(`/api/m/${mb.id}`);
    expect(await r.json()).toEqual({ publicKey: mb.publicKey, paused: false, full: false, resetsAt: null });
    expect((await api("/api/m/doesnotexist")).status).toBe(404);
  });

  it("stops creating mailboxes at the cap", async () => {
    for (let i = 0; i < 25; i++) expect((await post("/api/mailboxes", { publicKey: (await newRecipient()).publicKey })).status).toBe(201);
    const r = await post("/api/mailboxes", { publicKey: (await newRecipient()).publicKey });
    expect(r.status).toBe(403);
    expect(await err(r)).toBe("registrations_closed");
  });

  it("asks for the invite code when one is set", async () => {
    const e = env as any;
    e.INVITE_CODE = "let-me-in";
    try {
      const pk = (await newRecipient()).publicKey;
      const wrong = await post("/api/mailboxes", { publicKey: pk, inviteCode: "nope" });
      expect(wrong.status).toBe(403);
      expect(await err(wrong)).toBe("bad_invite_code");
      expect((await post("/api/mailboxes", { publicKey: pk })).status).toBe(403);
      expect((await post("/api/mailboxes", { publicKey: pk, inviteCode: "let-me-in" })).status).toBe(201);
    } finally {
      e.INVITE_CODE = "";
    }
  });

  it("limits registrations per client", async () => {
    const ip = freshIp();
    const pk = (await newRecipient()).publicKey;
    for (let i = 0; i < 5; i++) expect((await post("/api/mailboxes", { publicKey: pk }, { ip })).status).toBe(201);
    const r = await post("/api/mailboxes", { publicKey: pk }, { ip });
    expect(r.status).toBe(429);
    expect(r.headers.get("retry-after")).toBeTruthy();
  });
});

describe("sending", () => {
  it("fills after 7 letters and reopens next week", async () => {
    const mb = await registerMailbox();
    for (let i = 0; i < 7; i++) expect((await sendLetter(mb)).status).toBe(201);

    const eighth = await sendLetter(mb);
    expect(eighth.status).toBe(409);
    expect(await err(eighth)).toBe("mailbox_full");

    const info = (await (await api(`/api/m/${mb.id}`)).json()) as any;
    expect(info.full).toBe(true);
    expect(info.resetsAt).toBe("2027-01-04T00:00:00.000Z"); // next Monday

    vi.setSystemTime(Date.parse("2027-01-04T00:00:01Z"));
    expect((await sendLetter(mb)).status).toBe(201);
  });

  it("keeps mailboxes independent", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    for (let i = 0; i < 7; i++) await sendLetter(a);
    expect((await sendLetter(b)).status).toBe(201);
  });

  it("rejects badly formed letters and unknown mailboxes", async () => {
    const mb = await registerMailbox();
    const good = await encryptLetter(mb.publicKey, "hi", "");
    const pow = { id: "x", counter: 0 };
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, pow, ct: "short" })).status).toBe(400);
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, pow, v: 2 })).status).toBe(400);
    expect((await post(`/api/m/nosuchbox1/letters`, { ...good, pow })).status).toBe(404);
  });
});

describe("abuse protection", () => {
  it("lets one client send only a couple of letters a day to a mailbox", async () => {
    const mb = await registerMailbox();
    const ip = freshIp();
    expect((await sendLetter(mb, "one", "", ip)).status).toBe(201);
    expect((await sendLetter(mb, "two", "", ip)).status).toBe(201);
    const third = await sendLetter(mb, "three", "", ip);
    expect(third.status).toBe(429);
    expect(await err(third)).toBe("rate_limited");

    // Another client is unaffected, and so is the same client the next day.
    expect((await sendLetter(mb)).status).toBe(201);
    vi.setSystemTime(START + DAY);
    expect((await sendLetter(mb, "tomorrow", "", ip)).status).toBe(201);
  });

  it("treats a whole IPv6 /64 as one client", async () => {
    const mb = await registerMailbox();
    expect((await sendLetter(mb, "a", "", "2001:db8:1:2::1")).status).toBe(201);
    expect((await sendLetter(mb, "b", "", "2001:db8:1:2:aaaa::2")).status).toBe(201);
    expect((await sendLetter(mb, "c", "", "2001:db8:1:2:ffff:ffff:ffff:ffff")).status).toBe(429);
  });

  it("requires proof of work, once per letter", async () => {
    const mb = await registerMailbox();
    const letter = await encryptLetter(mb.publicKey, "hi", "");

    // No proof.
    expect((await post(`/api/m/${mb.id}/letters`, letter)).status).toBe(400);

    // Wrong work.
    const ch = (await (await api(`/api/m/${mb.id}/challenge`)).json()) as any;
    let bad = 0;
    for (; ; bad++) {
      const d = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${ch.salt}:${bad}`)));
      if (leadingZeroBits(d) < ch.bits) break;
    }
    const wrong = await post(`/api/m/${mb.id}/letters`, { ...letter, pow: { id: ch.id, counter: bad } });
    expect(wrong.status).toBe(403);
    expect(await err(wrong)).toBe("bad_pow");

    // That challenge is now spent, even for the right answer.
    const spent = await post(`/api/m/${mb.id}/letters`, { ...letter, pow: { id: ch.id, counter: 0 } });
    expect(spent.status).toBe(403);

    // A challenge for another mailbox is useless here.
    const other = await registerMailbox();
    const och = (await (await api(`/api/m/${other.id}/challenge`)).json()) as any;
    expect((await post(`/api/m/${mb.id}/letters`, { ...letter, pow: { id: och.id, counter: 0 } })).status).toBe(403);

    // Honest path still works.
    expect((await sendLetter(mb)).status).toBe(201);
  });

  it("expires challenges", async () => {
    const mb = await registerMailbox();
    const ch = (await (await api(`/api/m/${mb.id}/challenge`)).json()) as any;
    vi.setSystemTime(START + 11 * 60_000);
    const letter = await encryptLetter(mb.publicKey, "hi", "");
    expect((await post(`/api/m/${mb.id}/letters`, { ...letter, pow: { id: ch.id, counter: 0 } })).status).toBe(403);
  });

  it("limits how many challenges one client can ask for", async () => {
    const mb = await registerMailbox();
    const ip = freshIp();
    for (let i = 0; i < 30; i++) expect((await api(`/api/m/${mb.id}/challenge`, { ip })).status).toBe(200);
    expect((await api(`/api/m/${mb.id}/challenge`, { ip })).status).toBe(429);
  });

  it("refuses cross-site and non-JSON posts", async () => {
    const mb = await registerMailbox();
    const cross = await post("/api/mailboxes", { publicKey: mb.publicKey }, { headers: { origin: "https://evil.example" } });
    expect(cross.status).toBe(403);
    expect(await err(cross)).toBe("bad_origin");

    const same = await post("/api/mailboxes", { publicKey: mb.publicKey }, { headers: { origin: "https://postbox.test" } });
    expect(same.status).toBe(201);

    const plain = await post("/api/mailboxes", { publicKey: mb.publicKey }, { headers: { "content-type": "text/plain" } });
    expect(plain.status).toBe(415);
  });

  it("sends hardening headers on API responses", async () => {
    const r = await api("/api/m/doesnotexist");
    expect(r.headers.get("cache-control")).toBe("no-store");
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
    expect(r.headers.get("referrer-policy")).toBe("no-referrer");
    expect(r.headers.get("content-security-policy")).toContain("default-src 'none'");
  });
});

describe("owner controls", () => {
  it("pauses and resumes the mailbox", async () => {
    const mb = await registerMailbox();
    const paused = await post("/api/me/pause", { paused: true }, { token: mb.token });
    expect(((await paused.json()) as any).paused).toBe(true);

    expect(((await (await api(`/api/m/${mb.id}`)).json()) as any).paused).toBe(true);
    const blocked = await sendLetter(mb);
    expect(blocked.status).toBe(423);
    expect(await err(blocked)).toBe("mailbox_paused");

    await post("/api/me/pause", { paused: false }, { token: mb.token });
    expect((await sendLetter(mb)).status).toBe(201);
    expect((await post("/api/me/pause", { paused: "yes" }, { token: mb.token })).status).toBe(400);
    expect((await post("/api/me/pause", { paused: true })).status).toBe(401);
  });

  it("makes a new link and kills the old one, keeping letters", async () => {
    const rcpt = await newRecipient();
    const mb = await registerMailbox(0, rcpt.publicKey);
    await sendLetter(mb, "kept", "");

    const rotated = (await (await post("/api/me/rotate-link", {}, { token: mb.token })).json()) as any;
    expect(rotated.id).toMatch(/^[a-z0-9]{12}$/);
    expect(rotated.id).not.toBe(mb.id);

    expect((await api(`/api/m/${mb.id}`)).status).toBe(404);
    expect((await sendLetter(mb)).status).toBe(404);
    expect((await api(`/api/m/${rotated.id}`)).status).toBe(200);

    const s = (await (await api("/api/me", { token: mb.token })).json()) as any;
    expect(s).toMatchObject({ id: rotated.id, pending: 1 });
    const opened = (await (await post("/api/me/open", {}, { token: mb.token })).json()) as any;
    expect(await decryptLetter(rcpt, opened.letter)).toEqual({ m: "kept", n: "" });
  });
});

describe("owner", () => {
  it("requires the token", async () => {
    expect((await api("/api/me")).status).toBe(401);
    expect((await api("/api/me", { token: "x".repeat(43) })).status).toBe(401);
  });

  it("opens one letter a day, oldest first, and the owner can decrypt", async () => {
    const rcpt = await newRecipient();
    const mb = await registerMailbox(0, rcpt.publicKey);
    await sendLetter(mb, "first", "Ann");
    await sendLetter(mb, "second", "");

    let s = (await (await api("/api/me", { token: mb.token })).json()) as any;
    expect(s).toMatchObject({ pending: 2, openedToday: false, weekCount: 2, capacity: 7, paused: false });

    const o1 = await post("/api/me/open", {}, { token: mb.token });
    expect(o1.status).toBe(200);
    expect(await decryptLetter(rcpt, ((await o1.json()) as any).letter)).toEqual({ m: "first", n: "Ann" });

    const again = await post("/api/me/open", {}, { token: mb.token });
    expect(again.status).toBe(429);
    expect(((await again.json()) as any).nextOpenAt).toBe("2026-12-31T00:00:00.000Z");

    s = (await (await api("/api/me", { token: mb.token })).json()) as any;
    expect(s).toMatchObject({ pending: 1, openedToday: true });

    // Only the opened letter is listed.
    const list = (await (await api("/api/me/letters", { token: mb.token })).json()) as any;
    expect(list.letters).toHaveLength(1);

    vi.setSystemTime(START + DAY);
    const o2 = await post("/api/me/open", {}, { token: mb.token });
    expect(await decryptLetter(rcpt, ((await o2.json()) as any).letter)).toEqual({ m: "second", n: "" });

    vi.setSystemTime(START + 2 * DAY);
    expect((await post("/api/me/open", {}, { token: mb.token })).status).toBe(404);
  });

  it("does not let someone else read the mailbox", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await sendLetter(a);
    const s = (await (await api("/api/me", { token: b.token })).json()) as any;
    expect(s.pending).toBe(0);
  });

  it("uses the owner's time zone for 'a day'", async () => {
    const mb = await registerMailbox(120); // UTC+2
    await sendLetter(mb);
    await sendLetter(mb);
    // 21:30 UTC = 23:30 local; open, then 00:30 local (22:30 UTC) is a new day.
    vi.setSystemTime(Date.parse("2026-12-30T21:30:00Z"));
    expect((await post("/api/me/open", {}, { token: mb.token, tz: 120 })).status).toBe(200);
    vi.setSystemTime(Date.parse("2026-12-30T22:30:00Z"));
    expect((await post("/api/me/open", {}, { token: mb.token, tz: 120 })).status).toBe(200);
  });
});
