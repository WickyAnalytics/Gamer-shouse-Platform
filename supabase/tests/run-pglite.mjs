// Same as run.sh, without a Postgres server: every migration on an in-memory PGlite database, the new ones (08+)
// twice (they must be re-runnable), then the SQL tests. Never touches Supabase.
//   npm run test:sql:lite              all tests
//   npm run test:sql:lite -- market    only tests whose file name contains "market"
import { readdirSync } from "node:fs";
import { loadSql, migratedDb, testsDir } from "./pglite-db.mjs";

const only = process.argv.slice(2);
const say = (label, e) => console.log(e ? "FAIL" : "ok  ", label, e ? "→ " + e.message : "");
const db = await migratedDb(say).catch(() => process.exit(1));
// 52: the older tests make their boosters by hand; test_identity.sql switches the identity check on again
await db.exec("update public.identity_settings set required = false");
let failed = 0;
const tests = readdirSync(testsDir)
  .filter((f) => /^test_.*\.sql$/.test(f) && (!only.length || only.some((o) => f.includes(o))))
  .sort();
for (const t of tests) {
  // psql runs each test file in a new session: start each one clean here too
  await db.exec(
    "reset role; reset all; select set_config('request.jwt.claims', '', false), set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claim.role', '', false);",
  );
  try {
    await db.exec(loadSql("tests/" + t));
    say("tests/" + t);
  } catch (e) {
    say("tests/" + t, e);
    failed++;
    await db.exec("rollback; reset role;").catch(() => {});
  }
}
process.exit(failed ? 1 : 0);
