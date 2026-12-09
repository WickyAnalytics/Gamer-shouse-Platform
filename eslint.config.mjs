import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

// Security rules from the migration brief (hard rules 2 and 7), enforced here rather than by review:
//  - `.from(` (direct table access) only in the two fenced files: table-reads.ts (reads the old site did) and
//    table-writes.ts (the old RLS-guarded saves george chose to keep for now, see docs/MIGRATION_NOTES.md).
//  - only RPC wrappers in src/lib/supabase/rpc call `.rpc(`.
//  - `dangerouslySetInnerHTML` only inside src/components/system/SafeHtml.tsx.
//  - the service-role key never appears in app code.
const FROM = { selector: "CallExpression[callee.property.name='from']:not([callee.object.name=/^(Array|Buffer|Object|Uint8Array)$/])", message: "Direct table access is only allowed in src/lib/supabase/table-reads.ts / table-writes.ts. Use an RPC wrapper." };
const RPC = { selector: "CallExpression[callee.property.name='rpc']", message: "Call RPCs through the typed wrappers in src/lib/supabase/rpc/." };
const DSIH = { selector: "JSXAttribute[name.name='dangerouslySetInnerHTML']", message: "Use <SafeHtml> (sanitized) instead." };
const SERVICE = { selector: "Literal[value=/service_role|SERVICE_ROLE/]", message: "The service-role key must never be used in the site." };

export default defineConfig([
  ...nextVitals,
  ...nextTs,
  globalIgnores([".next/**", "out/**", "build/**", "next-env.d.ts", "legacy/**", "supabase/**", "tools/**", "coverage/**", "playwright-report/**", "test-results/**", "src/types/database.ts"]),
  {
    files: ["src/**/*.{ts,tsx}"],
    rules: {
      "no-restricted-syntax": ["error", FROM, RPC, DSIH, SERVICE],
      "@typescript-eslint/no-explicit-any": "error",
      "no-restricted-imports": ["error", { patterns: [{ group: ["**/table-writes"], message: "table-writes may only be imported by the allow-listed feature files (see eslint.config.mjs)." }] }],
    },
  },
  { files: ["src/lib/supabase/table-reads.ts", "src/lib/supabase/table-writes.ts", "src/lib/supabase/storage.ts"], rules: { "no-restricted-syntax": ["error", RPC, DSIH, SERVICE] } },
  { files: ["src/lib/supabase/rpc/**/*.ts", "src/lib/supabase/rpc.ts"], rules: { "no-restricted-syntax": ["error", FROM, DSIH, SERVICE] } },
  { files: ["src/components/system/SafeHtml.tsx"], rules: { "no-restricted-syntax": ["error", FROM, RPC, SERVICE] } },
  // Allow-list of files that may import table-writes (grows as features are ported; each one is listed in the inventory §5).
  { files: ["src/features/*/admin-writes.ts"], rules: { "no-restricted-imports": "off" } },
]);
