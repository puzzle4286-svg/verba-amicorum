import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { encryptLetter } from "../public/crypto.js";
import { api, decryptLetter, newRecipient, post, registerMailbox } from "./helpers";

// Wednesday 2026-12-30 12:00 UTC
const START = Date.parse("2026-12-30T12:00:00Z");
const DAY = 86_400_000;

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(START);
});
afterEach(() => vi.useRealTimers());

const letter = (publicKey: string, text = "hello", name = "Sam") => encryptLetter(publicKey, text, name);

describe("mailboxes", () => {
  it("rejects a malformed public key", async () => {
    expect((await post("/api/mailboxes", { publicKey: "nope" })).status).toBe(400);
  });

  it("serves the public key and open status", async () => {
    const mb = await registerMailbox();
    const r = await api(`/api/m/${mb.id}`);
    expect(await r.json()).toEqual({ publicKey: mb.publicKey, full: false, resetsAt: null });
    expect((await api("/api/m/doesnotexist")).status).toBe(404);
  });
});

describe("sending", () => {
  it("fills after 7 letters and reopens next week", async () => {
    const mb = await registerMailbox();
    for (let i = 0; i < 7; i++) {
      expect((await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey))).status).toBe(201);
    }
    const eighth = await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey));
    expect(eighth.status).toBe(409);
    expect(((await eighth.json()) as any).error).toBe("mailbox_full");

    const info = (await (await api(`/api/m/${mb.id}`)).json()) as any;
    expect(info.full).toBe(true);
    expect(info.resetsAt).toBe("2027-01-04T00:00:00.000Z"); // next Monday

    vi.setSystemTime(Date.parse("2027-01-04T00:00:01Z"));
    expect((await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey))).status).toBe(201);
  });

  it("keeps mailboxes independent", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    for (let i = 0; i < 7; i++) await post(`/api/m/${a.id}/letters`, await letter(a.publicKey));
    expect((await post(`/api/m/${b.id}/letters`, await letter(b.publicKey))).status).toBe(201);
  });

  it("rejects badly formed letters and unknown mailboxes", async () => {
    const mb = await registerMailbox();
    const good = await letter(mb.publicKey);
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, ct: "short" })).status).toBe(400);
    expect((await post(`/api/m/${mb.id}/letters`, { ...good, v: 2 })).status).toBe(400);
    expect((await post(`/api/m/nosuchbox1/letters`, good)).status).toBe(404);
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
    await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey, "first", "Ann"));
    await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey, "second", ""));

    let s = (await (await api("/api/me", { token: mb.token })).json()) as any;
    expect(s).toMatchObject({ pending: 2, openedToday: false, weekCount: 2, capacity: 7 });

    const o1 = await post("/api/me/open", {}, { token: mb.token });
    expect(o1.status).toBe(200);
    const l1 = ((await o1.json()) as any).letter;
    expect(await decryptLetter(rcpt, l1)).toEqual({ m: "first", n: "Ann" });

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
    const none = await post("/api/me/open", {}, { token: mb.token });
    expect(none.status).toBe(404);
  });

  it("does not let someone else read the mailbox", async () => {
    const a = await registerMailbox();
    const b = await registerMailbox();
    await post(`/api/m/${a.id}/letters`, await letter(a.publicKey));
    const s = (await (await api("/api/me", { token: b.token })).json()) as any;
    expect(s.pending).toBe(0);
  });

  it("uses the owner's time zone for 'a day'", async () => {
    const mb = await registerMailbox(120); // UTC+2
    await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey));
    await post(`/api/m/${mb.id}/letters`, await letter(mb.publicKey));
    // 21:30 UTC = 23:30 local; open, then 00:30 local (22:30 UTC) is a new day.
    vi.setSystemTime(Date.parse("2026-12-30T21:30:00Z"));
    expect((await post("/api/me/open", {}, { token: mb.token, tz: 120 })).status).toBe(200);
    vi.setSystemTime(Date.parse("2026-12-30T22:30:00Z"));
    expect((await post("/api/me/open", {}, { token: mb.token, tz: 120 })).status).toBe(200);
  });
});
