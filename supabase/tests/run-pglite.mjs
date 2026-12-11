// Same as run.sh, without a Postgres server: every migration on an in-memory PGlite database, the new ones (08+)
// twice (they must be re-runnable), then the SQL tests. Never touches Supabase.
//   npm run test:sql:lite              all tests
//   npm run test:sql:lite -- market    only tests whose file name contains "market"
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const tests = dirname(fileURLToPath(import.meta.url));
const dir = join(tests, "..");
const only = process.argv.slice(2);
const db = new PGlite();
let failed = 0;

// psql commands the files use: \set (ignored) and \ir (include, relative to the tests folder)
const load = (f) =>
  readFileSync(join(dir, f), "utf8")
    .replace(/^\\set .*$/gm, "")
    .replace(/^\\ir (.*)$/gm, (_, p) => readFileSync(join(tests, p.trim()), "utf8"))
    .replace(/create extension if not exists pg_net[^;]*;/gi, "");

async function run(f, label = f, fatal = true) {
  try {
    await db.exec(load(f));
    console.log("ok  ", label);
  } catch (e) {
    console.log("FAIL", label, "→", e.message);
    failed++;
    try {
      await db.exec("rollback; reset role;");
    } catch {}
    if (fatal) process.exit(1);
  }
}

await run("tests/supabase_stub.sql");
// 02_first_team.sql needs its owner account to exist (as in run.sh)
await db.exec("insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000000a', 'mostafa_hussien350@yahoo.com')");
const migs = readdirSync(dir).filter((f) => /^\d\d_.*\.sql$/.test(f)).sort();
for (const f of migs) await run(f);
for (const f of migs.filter((f) => +f.slice(0, 2) >= 8)) await run(f, f + " (2nd run)");
for (const t of readdirSync(tests)
  .filter((f) => /^test_.*\.sql$/.test(f) && (!only.length || only.some((o) => f.includes(o))))
  .sort()) {
  // psql runs each test file in a new session: start each one clean here too
  await db.exec("reset role; reset all; select set_config('request.jwt.claims', '', false), set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claim.role', '', false);");
  await run("tests/" + t, "tests/" + t, false);
}
process.exit(failed ? 1 : 0);
