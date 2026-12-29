import { applyD1Migrations } from "cloudflare:test";
import { env } from "cloudflare:workers";

const e = env as any;
await applyD1Migrations(e.DB, e.TEST_MIGRATIONS);
