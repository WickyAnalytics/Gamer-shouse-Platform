// Runs after `next build`. Fails the build when the static export could leak something.
//  1. A private order-history file anywhere in the project (it must never be published).
//  2. Secret names or values in out/: service-role key, Supabase secret keys, provider secrets, private keys.
//  3. A NEXT_PUBLIC_ variable in src/ that is not on the allow-list.
//  4. Order history (buyer data) in the HTML, as v7 once shipped.
import { readdirSync, readFileSync, statSync, existsSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url)); // fileURLToPath: also right on Windows (D:\…)
const skip = new Set(["node_modules", ".git", ".next", "legacy"]);
const walk = (d) => readdirSync(d).flatMap((f) => { const p = join(d, f); if (skip.has(f)) return []; return statSync(p).isDirectory() ? walk(p) : [p]; });
const fail = [];

for (const p of walk(root)) if (/history\.json$/i.test(p)) fail.push(`private history file in the project: ${relative(root, p)}`);

const ALLOWED = new Set(["NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_ANON_KEY", "NEXT_PUBLIC_TURNSTILE_SITE_KEY", "NEXT_PUBLIC_BASE_PATH", "NEXT_PUBLIC_SITE_URL"]);
for (const p of walk(join(root, "src")).concat(["next.config.ts"].map((f) => join(root, f)))) {
  if (!/\.(ts|tsx|js|mjs)$/.test(p)) continue;
  for (const m of readFileSync(p, "utf8").matchAll(/NEXT_PUBLIC_[A-Z0-9_]+/g)) if (!ALLOWED.has(m[0])) fail.push(`${relative(root, p)}: ${m[0]} is not an allowed public variable`);
}

const SECRET_NAMES = [/service_role/i, /SERVICE_ROLE/, /SUPABASE_SECRET/, /\bsb_secret_[A-Za-z0-9_-]{8,}/, /PAYPAL_SECRET/, /PAYPAL_CLIENT_SECRET/, /NOWPAYMENTS_API_KEY/, /NOWPAYMENTS_IPN_SECRET/, /ANTHROPIC_API_KEY/, /\bsk-ant-[A-Za-z0-9_-]{8,}/, /TURNSTILE_SECRET/, /SYNC_SECRET/, /DISCORD_BOT_TOKEN/, /-----BEGIN [A-Z ]*PRIVATE KEY-----/];
const out = join(root, "out");
if (!existsSync(out)) fail.push("out/ is missing: run next build first");
else for (const p of walk(out)) {
  if (!/\.(html|js|txt|json|xml|css|map)$/.test(p)) continue;
  const s = readFileSync(p, "utf8");
  for (const re of SECRET_NAMES) if (re.test(s)) fail.push(`${relative(root, p)} contains ${re}`);
  if (/\.html$/.test(p) && /__HISTORY|"buyer"\s*:/.test(s)) fail.push(`${relative(root, p)} contains order history`);
}

if (fail.length) { console.error("check-build FAILED:\n  " + [...new Set(fail)].join("\n  ")); process.exit(1); }
console.log("check-build: no secrets, no private history, public env allow-list respected");
