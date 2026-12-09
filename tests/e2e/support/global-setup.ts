import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

// A fresh local test database for every browser-test run (the commerce, account and staff suites use it).
export default function globalSetup() {
  if (process.env.E2E_SKIP_DB) return;
  execFileSync("bash", [fileURLToPath(new URL("./setup-db.sh", import.meta.url))], { stdio: "inherit" });
}
