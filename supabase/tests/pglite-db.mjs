// An in-memory PGlite database with every migration loaded (twice for 08+, which must be re-runnable), as run.sh
// builds on a local Postgres. Used by run-pglite.mjs (SQL tests) and tools/gen-db-types.mjs (TypeScript types).
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export const testsDir = dirname(fileURLToPath(import.meta.url));
export const sqlDir = join(testsDir, "..");

// psql commands the files use: \set (ignored) and \ir (include, relative to the tests folder)
export const loadSql = (f) =>
  readFileSync(join(sqlDir, f), "utf8")
    .replace(/^\\set .*$/gm, "")
    .replace(/^\\ir (.*)$/gm, (_, p) => readFileSync(join(testsDir, p.trim()), "utf8"))
    .replace(/create extension if not exists pg_net[^;]*;/gi, "");

/** Loads the stub and all migrations. `log(label, error?)` hears about each file. Throws on the first failure. */
export async function migratedDb(log = () => {}) {
  const db = new PGlite();
  const step = async (f, label = f) => {
    try {
      await db.exec(loadSql(f));
      log(label);
    } catch (e) {
      log(label, e);
      throw e;
    }
  };
  await step("tests/supabase_stub.sql");
  // 02_first_team.sql needs its owner account to exist (as in run.sh)
  await db.exec(
    "insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000000a', 'mostafa_hussien350@yahoo.com')",
  );
  const migs = readdirSync(sqlDir)
    .filter((f) => /^\d\d_.*\.sql$/.test(f))
    .sort();
  for (const f of migs) await step(f);
  for (const f of migs.filter((f) => +f.slice(0, 2) >= 8)) await step(f, f + " (2nd run)");
  return db;
}
