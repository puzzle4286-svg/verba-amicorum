import { describe, expect, it } from "vitest";
import { dayStartUtc, nextWeekStartUtc, weekIndex } from "../src/time";

const t = (s: string) => Date.parse(s);

describe("time", () => {
  it("weeks start on Monday", () => {
    // Sun 2026-12-27 and Mon 2026-12-28 are in different weeks.
    expect(weekIndex(t("2026-12-27T23:59:00Z"), 0)).toBe(weekIndex(t("2026-12-21T00:00:00Z"), 0));
    expect(weekIndex(t("2026-12-28T00:00:00Z"), 0)).toBe(weekIndex(t("2026-12-27T23:59:00Z"), 0) + 1);
  });

  it("respects the owner's offset", () => {
    // Sun 23:30 UTC is already Monday 00:30 in UTC+1.
    const now = t("2026-12-27T23:30:00Z");
    expect(weekIndex(now, 60)).toBe(weekIndex(now, 0) + 1);
    expect(new Date(nextWeekStartUtc(now, 60)).toISOString()).toBe("2027-01-03T23:00:00.000Z");
  });

  it("finds local midnight", () => {
    expect(new Date(dayStartUtc(t("2026-12-29T10:00:00Z"), 120)).toISOString()).toBe("2026-12-28T22:00:00.000Z");
  });
});

import { normalizeIp } from "../src/security";

describe("normalizeIp", () => {
  it("keeps IPv4 and groups IPv6 by /64", () => {
    expect(normalizeIp("203.0.113.7")).toBe("203.0.113.7");
    expect(normalizeIp("2001:db8:1:2:3:4:5:6")).toBe("2001:db8:1:2");
    expect(normalizeIp("2001:0DB8:0001:0002::9")).toBe("2001:db8:1:2");
    expect(normalizeIp("2001:db8::1")).toBe("2001:db8:0:0");
    expect(normalizeIp("::1")).toBe("0:0:0:0");
    expect(normalizeIp("::ffff:203.0.113.7")).toBe("::ffff:203.0.113.7");
  });
});
