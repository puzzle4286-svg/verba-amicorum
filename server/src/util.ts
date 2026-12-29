export interface Env {
  DB: D1Database;
  ASSETS: Fetcher;
  /** Letters per mailbox per week. Default 7. */
  WEEKLY_CAPACITY?: string;
  /** Turnstile public site key (shown to the sending page). */
  TURNSTILE_SITE_KEY?: string;
  /** Turnstile secret key (`wrangler secret put TURNSTILE_SECRET`). Letters are refused without it. */
  TURNSTILE_SECRET?: string;
  /** Secret for the server owner's overview (`wrangler secret put ADMIN_TOKEN`). Without it there is none. */
  ADMIN_TOKEN?: string;
}

export class HttpError extends Error {
  constructor(
    public status: number,
    public code: string,
    public extra: Record<string, unknown> = {},
  ) {
    super(code);
  }
}

export const API_HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
  "referrer-policy": "no-referrer",
  "content-security-policy": "default-src 'none'; frame-ancestors 'none'",
};

export const json = (data: unknown, status = 200, extra: Record<string, string> = {}) =>
  new Response(JSON.stringify(data), { status, headers: { ...API_HEADERS, ...extra } });

export function intVar(v: string | undefined, fallback: number, min = 1, max = 1_000_000): number {
  const n = Number(v);
  return Number.isInteger(n) && n >= min && n <= max ? n : fallback;
}

export function randomBytes(n: number): Uint8Array {
  return crypto.getRandomValues(new Uint8Array(n));
}

export function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function sha256Hex(text: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Invite codes are typed by people: ignore case, dashes and spaces. */
export const normalizeInvite = (s: unknown) => String(s ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");

const MAX_BODY = 4096;

export async function readJson(req: Request): Promise<Record<string, unknown>> {
  const text = await req.text();
  if (text.length > MAX_BODY) throw new HttpError(413, "too_large");
  try {
    const v = JSON.parse(text);
    if (v && typeof v === "object" && !Array.isArray(v)) return v as Record<string, unknown>;
  } catch {
    /* fall through */
  }
  throw new HttpError(400, "bad_json");
}
