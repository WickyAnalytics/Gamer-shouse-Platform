// Answers the site's Supabase calls from the local test database (setup-db.sh), so browser tests exercise the real
// SQL (prices, permissions, row rules) without a Supabase project. Only what the site uses is supported:
//   POST /rest/v1/rpc/<fn>                 → public.<fn>(named args) as the caller's role
//   GET  /rest/v1/<table>?select&filters   → select … with row-level security as the caller's role
//   /auth/v1/token, /auth/v1/user, /auth/v1/logout → a signed-in test user (unsigned JWT; supabase-js does not verify)
// Local Postgres only. Never point this at Supabase.
import { spawn } from "node:child_process";
import type { Page, Route } from "@playwright/test";

export const E2E_DB = process.env.E2E_DB || "gh_e2e";

// E2E_PGLITE=1: no Postgres server needed. The same migrations + fixtures.sql are loaded once per test worker into an
// in-memory PGlite (supabase/tests/pglite-db.mjs), and every query runs there. Output is shaped like `psql -qAt`.
type PgLite = {
  exec: (
    q: string,
  ) => Promise<Array<{ rows: Array<Record<string, unknown>>; fields: Array<{ name: string; dataTypeID: number }> }>>;
};
let lite: Promise<PgLite> | null = null;
function liteDb(): Promise<PgLite> {
  lite ??= (async () => {
    const helper = new URL("../../../supabase/tests/pglite-db.mjs", import.meta.url).href;
    const { migratedDb } = (await import(helper)) as { migratedDb: () => Promise<PgLite> };
    const db = await migratedDb();
    const { readFileSync } = await import("node:fs");
    await db.exec(readFileSync(new URL("./fixtures.sql", import.meta.url), "utf8"));
    return db;
  })();
  return lite;
}
// json (114) and jsonb (3802) print as JSON text, as psql does (PGlite hands them over already parsed)
const cell = (v: unknown, type = 0) =>
  (type === 114 || type === 3802) && v !== null && v !== undefined
    ? JSON.stringify(v)
    : v === null || v === undefined
      ? ""
      : typeof v === "boolean"
        ? v
          ? "t"
          : "f"
        : v instanceof Date
          ? v.toISOString()
          : typeof v === "object"
            ? JSON.stringify(v)
            : String(v);
async function litePsql(sql: string): Promise<string> {
  const db = await liteDb();
  try {
    const res = await db.exec(sql);
    return res
      .filter((r) => r.fields.length)
      .flatMap((r) => r.rows.map((row) => r.fields.map((f) => cell(row[f.name], f.dataTypeID)).join("|")))
      .join("\n")
      .trim();
  } catch (e) {
    await db.exec("rollback; reset role;").catch(() => {});
    throw new Error(((e as Error).message || "SQL error").split("\n")[0]);
  }
}

export function psql(sql: string, db = E2E_DB): Promise<string> {
  if (process.env.E2E_PGLITE) return litePsql(sql);
  return new Promise((resolve, reject) => {
    const p = spawn("psql", ["-qAtX", "-v", "ON_ERROR_STOP=1", "-d", db], { stdio: ["pipe", "pipe", "pipe"] });
    let out = "",
      err = "";
    p.stdout.on("data", (d) => (out += d));
    p.stderr.on("data", (d) => (err += d));
    p.on("close", (code) =>
      code
        ? reject(new Error(err.replace(/^(psql:[^\n]*?)?ERROR:\s+/m, "").split("\n")[0] || "SQL error"))
        : resolve(out.trim()),
    );
    p.stdin.end(sql);
  });
}
const tag = () => "q" + Math.random().toString(36).slice(2, 10);
export const lit = (s: string) => {
  const t = tag();
  return `$${t}$${s}$${t}$`;
};
const ident = (s: string) => {
  if (!/^[a-z_][a-z0-9_]*$/.test(s)) throw new Error("bad name " + s);
  return s;
};

type Sig = { names: string[]; types: string[]; nargs: number; ndefaults: number; retset: boolean; ret: string };
const sigs = new Map<string, Sig[]>();
async function signatures(fn: string) {
  if (!sigs.has(fn)) {
    const rows = await psql(
      `select json_agg(json_build_object('names', coalesce(proargnames, '{}'), 'types', proargtypes::regtype[]::text[], 'nargs', pronargs, 'ndefaults', pronargdefaults, 'retset', proretset, 'ret', prorettype::regtype::text))
       from pg_proc where proname = ${lit(fn)} and pronamespace = 'public'::regnamespace`,
    );
    sigs.set(fn, (JSON.parse(rows || "null") as Sig[] | null) ?? []);
  }
  return sigs.get(fn)!;
}
const argExpr = (j: string, name: string, type: string) =>
  /^jsonb?$/.test(type)
    ? `(${j}::jsonb -> ${lit(name)})::${type}`
    : type.endsWith("[]")
      ? `(select array_agg(x) from jsonb_array_elements_text(case when jsonb_typeof(${j}::jsonb -> ${lit(name)}) = 'array' then ${j}::jsonb -> ${lit(name)} end) x)::${type}`
      : `(${j}::jsonb ->> ${lit(name)})::${type}`;

/** key: the x-order-key header (47). A guest order made directly with rpc() gets TEST_KEY; open it with trackUrl(). */
export type Who = { role: "anon" | "authenticated"; sub?: string; email?: string; key?: string };
export const TEST_KEY = "e2e-guest-key-" + "0".repeat(30);
export const trackUrl = (code: string) => `./track/?code=${code}#k=${TEST_KEY}`;
const asRole = (who: Who, body: string) =>
  `begin;
do $$ begin perform set_config('request.jwt.claims', ${lit(JSON.stringify({ role: who.role, ...(who.sub ? { sub: who.sub, email: who.email, aal: "aal1" } : {}) }))}, true);
  perform set_config('request.headers', ${lit(JSON.stringify({ "x-order-key": who.key ?? (who.role === "anon" ? TEST_KEY : "") }))}, true); end $$;
set local role ${who.role};
${body};
commit;`;

export async function rpc(fn: string, args: Record<string, unknown>, who: Who = { role: "anon" }) {
  const keys = Object.keys(args);
  const cand = (await signatures(ident(fn)))
    .filter((s) => keys.every((k) => s.names.includes(k)) && s.nargs - s.ndefaults <= keys.length)
    .sort((a, b) => a.nargs - b.nargs)[0];
  if (!cand)
    throw Object.assign(new Error(`Could not find the function public.${fn} with those arguments`), {
      code: "PGRST202",
    });
  const j = lit(JSON.stringify(args));
  const call = `public.${fn}(${keys.map((k) => `${ident(k)} => ${argExpr(j, k, cand.types[cand.names.indexOf(k)]!)}`).join(", ")})`;
  const sel = cand.retset
    ? `select coalesce(json_agg(r), '[]'::json) from ${call} r`
    : cand.ret === "void"
      ? `select ${call}`
      : `select to_json(${call})`;
  const out = await psql(asRole(who, sel));
  return cand.ret === "void" || out === "" ? null : JSON.parse(out);
}

const OPS: Record<string, string> = { eq: "=", neq: "<>", gt: ">", gte: ">=", lt: "<", lte: "<=" };
function cond(col: string, expr: string): string {
  const m = expr.match(/^(not\.)?(eq|neq|gt|gte|lt|lte|is|in|like|ilike)\.(.*)$/s);
  if (!m) throw new Error("unsupported filter " + expr);
  const [, not, op, v] = m as unknown as [string, string | undefined, string, string];
  const c = ident(col);
  const s =
    op === "is"
      ? `${c} is ${v === "null" ? "null" : v === "true" ? "true" : "false"}`
      : op === "in"
        ? `${c}::text in (${v
            .replace(/^\(|\)$/g, "")
            .split(",")
            .map((x) => lit(x.replace(/^"|"$/g, "")))
            .join(",")})`
        : op === "like" || op === "ilike"
          ? `${c}::text ${op} ${lit(v.replace(/\*/g, "%"))}`
          : `${c} ${OPS[op]} ${lit(v)}`;
  return not ? `not (${s})` : s;
}
export async function select(table: string, params: URLSearchParams, who: Who = { role: "anon" }, single = false) {
  const cols = (params.get("select") || "*")
    .split(",")
    .map((c) => (c === "*" ? "*" : ident(c.trim())))
    .join(", ");
  const where: string[] = [];
  let order = "",
    limit = "",
    offset = "";
  for (const [k, v] of params) {
    if (k === "select") continue;
    if (k === "order")
      order =
        " order by " +
        v
          .split(",")
          .map((o) => {
            const [c, dir, nulls] = o.split(".");
            return `${ident(c!)} ${dir === "desc" ? "desc" : "asc"}${nulls === "nullslast" ? " nulls last" : nulls === "nullsfirst" ? " nulls first" : ""}`;
          })
          .join(", ");
    else if (k === "limit") limit = ` limit ${+v}`;
    else if (k === "offset") offset = ` offset ${+v}`;
    else if (k === "or")
      where.push(
        "(" +
          v
            .replace(/^\(|\)$/g, "")
            .split(",")
            .map((p) => {
              const i = p.indexOf(".");
              return cond(p.slice(0, i), p.slice(i + 1));
            })
            .join(" or ") +
          ")",
      );
    else where.push(cond(k, v));
  }
  const q = `select ${cols} from public.${ident(table)}${where.length ? " where " + where.join(" and ") : ""}${order}${limit}${offset}`;
  const out = await psql(asRole(who, `select coalesce(json_agg(t), '[]'::json) from (${q}) t`));
  const rows = JSON.parse(out || "[]") as unknown[];
  return single ? (rows[0] ?? null) : rows;
}

/** Table writes the way PostgREST does them (insert / upsert / update / delete with filters), as the caller's role,
 *  so row-level security applies. Only the fenced table-writes.ts uses these. */
export async function write(
  method: string,
  table: string,
  params: URLSearchParams,
  body: unknown,
  who: Who,
  prefer: string,
) {
  const where: string[] = [];
  let onConflict = "";
  for (const [k, v] of params) {
    if (k === "select" || k === "columns") continue;
    if (k === "on_conflict") onConflict = v;
    else where.push(cond(k, v));
  }
  const t = `public.${ident(table)}`;
  const ret = prefer.includes("return=representation") ? " returning *" : "";
  let q: string;
  if (method === "POST") {
    const rows = Array.isArray(body) ? body : [body];
    const cols = [...new Set(rows.flatMap((r) => Object.keys(r as object)))];
    const j = lit(JSON.stringify(rows));
    const upsert = prefer.includes("resolution=merge-duplicates") && onConflict;
    q = `insert into ${t} (${cols.map(ident).join(", ")}) select ${cols.map(ident).join(", ")} from json_populate_recordset(null::${t}, ${j})${
      upsert
        ? ` on conflict (${onConflict.split(",").map(ident).join(", ")}) do update set ${cols
            .filter((c) => !onConflict.split(",").includes(c))
            .map((c) => `${ident(c)} = excluded.${ident(c)}`)
            .join(", ")}`
        : ""
    }${ret}`;
  } else if (method === "PATCH") {
    const b = body as Record<string, unknown>;
    const j = lit(JSON.stringify(b));
    q = `update ${t} set ${Object.keys(b)
      .map((c) => `${ident(c)} = (json_populate_record(null::${t}, ${j})).${ident(c)}`)
      .join(", ")}${where.length ? " where " + where.join(" and ") : ""}${ret}`;
  } else q = `delete from ${t}${where.length ? " where " + where.join(" and ") : ""}${ret}`;
  const out = await psql(asRole(who, ret ? `with w as (${q}) select coalesce(json_agg(w), '[]'::json) from w` : q));
  return ret ? (JSON.parse(out || "[]") as unknown[]) : null;
}

const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
export const fakeJwt = (sub: string, email: string) =>
  `${b64({ alg: "HS256", typ: "JWT" })}.${b64({ sub, email, role: "authenticated", aal: "aal1", exp: Math.floor(Date.now() / 1000) + 3600, iat: Math.floor(Date.now() / 1000) })}.sig`;
const whoOf = (route: Route): Who => {
  const h = route.request().headers(),
    key = h["x-order-key"] ?? ""; // "" = the browser sent none
  const a = h["authorization"] || "";
  const tok = a.replace(/^Bearer\s+/i, "").split(".")[1];
  try {
    const p = JSON.parse(Buffer.from(tok || "", "base64url").toString()) as {
      role?: string;
      sub?: string;
      email?: string;
    };
    if (p.role === "authenticated" && p.sub) return { role: "authenticated", sub: p.sub, email: p.email, key };
  } catch {
    /* anon key */
  }
  return { role: "anon", key };
};

/** Test accounts: email → user id in auth.users (created on first sign-in). Password is not checked. */
export async function ensureUser(email: string, name = "") {
  const id = await psql(
    `insert into auth.users(email, raw_user_meta_data, email_confirmed_at) select ${lit(email)}, ${lit(JSON.stringify({ name }))}, now() where not exists (select 1 from auth.users where email = ${lit(email)});
     select id from auth.users where email = ${lit(email)} order by created_at limit 1;`,
  );
  return id.split("\n").pop()!;
}

/** A 1×1 PNG, served for every proof screenshot. */
export const PNG1 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
export type MockLog = { rpc: Array<{ fn: string; args: Record<string, unknown> }> };
/** Route every Supabase call of `page` to the local database. Returns a log of the RPCs made. */
export async function mockSupabase(
  page: Page,
  opts: { overrides?: Record<string, (args: Record<string, unknown>) => unknown> } = {},
): Promise<MockLog> {
  const log: MockLog = { rpc: [] };
  // build the in-memory database (every SQL file) before the first page load, not during a test's first 5 s check
  if (process.env.E2E_PGLITE) await liteDb();
  await page.route("**/*.supabase.co/**", async (route) => {
    const req = route.request(),
      url = new URL(req.url()),
      path = url.pathname;
    const fail = (status: number, message: string, code = "P0001") =>
      route.fulfill({ status, json: { code, message, details: null, hint: null } });
    try {
      if (path.startsWith("/rest/v1/rpc/")) {
        const fn = path.slice("/rest/v1/rpc/".length),
          args = (req.postDataJSON() as Record<string, unknown> | null) ?? {};
        log.rpc.push({ fn, args });
        if (opts.overrides?.[fn]) return route.fulfill({ json: (await opts.overrides[fn]!(args)) ?? null });
        return route.fulfill({ json: await rpc(fn, args, whoOf(route)) });
      }
      if (path.startsWith("/rest/v1/") && ["POST", "PATCH", "DELETE"].includes(req.method())) {
        const out = await write(
          req.method(),
          path.slice("/rest/v1/".length),
          url.searchParams,
          req.postDataJSON(),
          whoOf(route),
          req.headers()["prefer"] || "",
        );
        return out ? route.fulfill({ status: 201, json: out }) : route.fulfill({ status: 204, body: "" });
      }
      if (path.startsWith("/rest/v1/") && req.method() === "GET") {
        const single = (req.headers()["accept"] || "").includes("vnd.pgrst.object");
        return route.fulfill({
          json: await select(path.slice("/rest/v1/".length), url.searchParams, whoOf(route), single),
        });
      }
      if (path === "/auth/v1/token" || path === "/auth/v1/signup") {
        const b = (req.postDataJSON() as { email?: string } | null) ?? {};
        const email = b.email || "client@example.com";
        const id = await ensureUser(email);
        const user = {
          id,
          email,
          aud: "authenticated",
          role: "authenticated",
          app_metadata: {},
          user_metadata: {},
          created_at: new Date().toISOString(),
        };
        return route.fulfill({
          json: {
            access_token: fakeJwt(id, email),
            token_type: "bearer",
            expires_in: 3600,
            expires_at: Math.floor(Date.now() / 1000) + 3600,
            refresh_token: "r-" + id,
            user,
          },
        });
      }
      if (path === "/auth/v1/user") {
        const w = whoOf(route);
        return w.sub
          ? route.fulfill({
              json: {
                id: w.sub,
                email: w.email,
                aud: "authenticated",
                role: "authenticated",
                app_metadata: {},
                user_metadata: {},
              },
            })
          : fail(401, "not signed in");
      }
      if (path === "/auth/v1/logout") return route.fulfill({ status: 204, body: "" });
      // password reset: the e-mail is not sent in tests; the request is what the tests look at
      if (path === "/auth/v1/recover") return route.fulfill({ json: {} });
      if (path.startsWith("/auth/v1/factors") || path.startsWith("/auth/v1/mfa"))
        return route.fulfill({ json: { all: [], totp: [] } });
      // Storage of the private "id-checks" bucket (52): the photos an admin deletes after the decision
      if (path === "/storage/v1/object/id-checks" && req.method() === "DELETE") {
        const names = (req.postDataJSON() as { prefixes: string[] }).prefixes;
        const gone: Array<{ name: string }> = [];
        for (const n of names)
          if ((await psql(asRole(whoOf(route), `select public.identity_can_delete(${lit(n)})`))) === "t") {
            await psql(`delete from storage.objects where bucket_id = 'id-checks' and name = ${lit(n)}`);
            gone.push({ name: n });
          }
        return route.fulfill({ json: gone });
      }
      // Storage, the private "order-proofs" (20_closeout.sql) and "id-checks" buckets: upload, signed link, and the file itself.
      // The bucket's own rules are checked with the same SQL functions the storage policies use.
      const sto = path.match(/^\/storage\/v1\/object\/(sign\/)?(order-proofs|id-checks)\/(.+)$/);
      if (sto) {
        const [, sign, bucket, name] = sto as unknown as [string, string | undefined, string, string];
        const file = decodeURIComponent(name);
        if (req.method() === "GET")
          return route.fulfill({ status: 200, contentType: "image/png", body: Buffer.from(PNG1, "base64") });
        if (sign) {
          const ok = await psql(asRole(whoOf(route), bucket === "id-checks" ? "select public.can_verify()" : `select public.proof_can_read(${lit(file)})`));
          return ok === "t"
            ? route.fulfill({ json: { signedURL: `/object/sign/${bucket}/${name}?token=e2e` } })
            : fail(400, "Object not found", "404");
        }
        const ok = await psql(asRole(whoOf(route), bucket === "id-checks" ? `select public.identity_can_upload(${lit(file)})` : `select public.proof_can_upload(${lit(file)})`));
        if (ok !== "t") return fail(403, "new row violates row-level security policy", "403");
        await psql(
          `insert into storage.objects(bucket_id, name, owner) values (${lit(bucket)}, ${lit(file)}, ${whoOf(route).sub ? lit(whoOf(route).sub!) : "null"})`,
        );
        return route.fulfill({ json: { Key: `${bucket}/${file}`, Id: file } });
      }
      if (path.startsWith("/realtime/")) return route.abort();
      return fail(404, `mock-supabase: ${req.method()} ${path} is not supported`, "PGRST404");
    } catch (e) {
      return fail(400, (e as Error).message);
    }
  });
  await page.routeWebSocket(/supabase\.co\/realtime/, (ws) => ws.close());
  return log;
}
