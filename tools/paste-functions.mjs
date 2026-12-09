// Makes the ONE-FILE versions of the Edge Functions for the Supabase dashboard editor
// (Edge Functions → Deploy a new function → Via Editor), from core.js + index.ts. Run: node tools/paste-functions.mjs
import { readFileSync, writeFileSync } from "node:fs";
const fn = (p) => new URL(`../supabase/functions/${p}`, import.meta.url);
for (const name of ["support", "payments", "discord", "captcha"]) {
  const core = readFileSync(fn(`${name}/core.js`), "utf8").replace(/^export /gm, "");
  const index = readFileSync(fn(`${name}/index.ts`), "utf8").split("\n").filter((l) => !/from "\.\/core\.js"/.test(l)).join("\n");
  const head = `// ONE-FILE version of the "${name}" function, for pasting into Supabase → Edge Functions → Deploy a new function → Via Editor.\n` +
    `// Name the function exactly: ${name}   After deploying: open the function → Details/Settings → turn "Verify JWT" OFF → Save.\n` +
    `// Generated from core.js + index.ts by source/tools/paste-functions.mjs. Do not edit by hand.\n`;
  // the import must stay at the top of the file
  const imports = index.split("\n").filter((l) => /^import /.test(l)), rest = index.split("\n").filter((l) => !/^import /.test(l));
  writeFileSync(fn(`${name}/paste-in-dashboard.ts`), head + imports.join("\n") + "\n\n" + core + "\n" + rest.join("\n"));
  console.log(`supabase/functions/${name}/paste-in-dashboard.ts written`);
}
