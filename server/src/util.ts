export interface Env {
  DB: D1Database;
  ASSETS: Fetcher;
  /** Letters per mailbox per week. Default 7. */
  WEEKLY_CAPACITY?: string;
  /** Leading zero bits the sending page must find. Default 16 (~65k hashes). */
  POW_BITS?: string;
  /** Letters one client may send to one mailbox per day. Default 2. */
  PER_IP_DAILY?: string;
  /** Most mailboxes this deployment will ever create. Default 25. */
  MAX_MAILBOXES?: string;
  /** Optional secret: required to create a mailbox when set. */
  INVITE_CODE?: string;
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
