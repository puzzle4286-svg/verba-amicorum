import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

// Stands in for Cloudflare's Turnstile siteverify during tests.
//   "good-*"   passes once    "outage-*" simulates Turnstile being down    anything else fails
const usedTokens = new Set<string>();
async function fakeTurnstile(request: Request): Promise<Response> {
  const url = new URL(request.url);
  if (url.hostname !== "challenges.cloudflare.com") throw new Error(`Unexpected outbound request to ${url.host}`);
  const form = new URLSearchParams(await request.text());
  const token = form.get("response") ?? "";
  if (token.startsWith("outage-")) return new Response("bad gateway", { status: 502 });
  const ok = form.get("secret") === "test-secret" && token.startsWith("good-") && !usedTokens.has(token);
  usedTokens.add(token);
  return Response.json({ success: ok });
}

export default defineConfig(async () => {
  const migrations = await readD1Migrations("./migrations");
  return {
    plugins: [
      cloudflareTest({
        wrangler: { configPath: "./wrangler.jsonc" },
        miniflare: {
          bindings: { TEST_MIGRATIONS: migrations, TURNSTILE_SECRET: "test-secret", ADMIN_TOKEN: "test-admin-token", TURNSTILE_SITE_KEY: "test-site-key" },
          outboundService: fakeTurnstile,
        },
      }),
    ],
    test: { setupFiles: ["./test/apply-migrations.ts"] },
  };
});
