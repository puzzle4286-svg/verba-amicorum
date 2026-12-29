// Proof of work for the sending page (shared with the tests and tools/send-letter.mjs).
// Find `counter` so SHA-256(`${salt}:${counter}`) starts with `bits` zero bits.

export function leadingZeroBits(bytes) {
  let n = 0;
  for (const b of bytes) {
    if (b === 0) {
      n += 8;
      continue;
    }
    return n + Math.clz32(b) - 24;
  }
  return n;
}

export async function solve(salt, bits) {
  const enc = new TextEncoder();
  const BATCH = 512;
  for (let start = 0; ; start += BATCH) {
    const digests = await Promise.all(
      Array.from({ length: BATCH }, (_, i) => crypto.subtle.digest("SHA-256", enc.encode(`${salt}:${start + i}`))),
    );
    for (let i = 0; i < BATCH; i++) {
      if (leadingZeroBits(new Uint8Array(digests[i])) >= bits) return start + i;
    }
  }
}

/** Ask the server for a challenge and solve it. Throws {status, code} on API errors. */
export async function getProof(base, mailboxId) {
  const res = await fetch(`${base}/api/m/${mailboxId}/challenge`);
  const body = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(body.error ?? "challenge failed"), { status: res.status, code: body.error, body });
  return { id: body.id, counter: await solve(body.salt, body.bits) };
}
