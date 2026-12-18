import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

// A fresh local test database for every browser-test run (the commerce, account and staff suites use it).
export default function globalSetup() {
  // E2E_PGLITE: each test worker builds its own in-memory database (mock-supabase.ts), no Postgres server needed
  if (process.env.E2E_SKIP_DB || process.env.E2E_PGLITE) return;
  execFileSync("bash", [fileURLToPath(new URL("./setup-db.sh", import.meta.url))], { stdio: "inherit" });
}
