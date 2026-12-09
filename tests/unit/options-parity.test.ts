// JS parseOptions/unitPrice (what the customer sees) must match SQL opt_parse/opt_price (what the database charges).
// Needs a local test database with the migrations loaded (supabase/tests/run.sh). Set GH_TEST_DB to its psql
// connection string, e.g. GH_TEST_DB=postgresql:///gh_test npm test. Skipped when GH_TEST_DB is not set.
import { describe, it, expect } from "vitest";
import { execFileSync } from "node:child_process";
import { optLabels, optText as optTextOf, parseOptions, unitPrice } from "@/features/pricing";
import { OPTION_LINES, PRICE_CASES } from "./fixtures-options";

const DB = process.env.GH_TEST_DB;
const lit = (s: unknown) => "'" + String(s).replaceAll("'", "''") + "'";
const sql = (q: string) =>
  execFileSync("psql", [DB ?? "", "-qAtX", "-v", "ON_ERROR_STOP=1", "-c", q], { encoding: "utf8" }).trim();

describe.skipIf(!DB)("JS ↔ SQL option parity", () => {
  for (const line of OPTION_LINES)
    it(`parses the same: ${line}`, () => {
      const out = sql(
        `select coalesce(json_agg(json_build_object('grp', grp, 'label', label, 'kind', kind, 'amt', amt) order by idx), '[]') from public.opt_parse(${lit(line)})`,
      );
      const rows = JSON.parse(out),
        js = parseOptions([line]);
      if (rows[0]?.kind === "range" || js[0]?.range) {
        const rg = JSON.parse(sql(`select public.opt_range(${lit(line)})`));
        expect({
          name: rows[0]?.grp,
          range: rg && {
            ...rg,
            rate: +rg.rate,
            brackets: rg.brackets.map((b: { rate: string }) => ({ ...b, rate: +b.rate })),
          },
          choices: [],
        }).toEqual(js[0]);
        return;
      }
      const addon = sql(`select public.opt_addon(${lit(line)})`) === "t";
      const fromSql = rows.length
        ? [
            {
              name: rows[0].grp,
              ...(addon ? { addon: true } : {}),
              choices: rows.map((r: { label: string; kind: string; amt: string }) => ({
                label: r.label,
                kind: r.kind,
                amt: +r.amt,
              })),
            },
          ]
        : [];
      expect(fromSql).toEqual(parseOptions([line]));
    });
  for (const c of PRICE_CASES)
    it(`prices the same: ${c.price} ${JSON.stringify(c.options)} ${JSON.stringify(c.picks)}`, () => {
      const js = unitPrice({ data: { price: c.price, options: c.options } }, c.picks);
      const labels = optLabels({ data: { options: c.options } }, c.picks);
      const isNum = /^\s*\$?\d+(\.\d+)?\s*$/.test(c.price);
      const db = isNum
        ? +sql(
            `select public.opt_price(${+c.price.replace(/[^0-9.]/g, "")}, ${lit(JSON.stringify(c.options))}::jsonb, ${lit(JSON.stringify(labels))}::jsonb)`,
          )
        : null;
      expect(db).toBe(js);
    });
  for (const c of PRICE_CASES)
    it(`labels the same: ${JSON.stringify(c.options)} ${JSON.stringify(c.picks)}`, () => {
      const js = optLabels({ data: { options: c.options } }, c.picks),
        r = { data: { options: c.options } };
      const db = sql(
        `select coalesce(public.opt_labels(${lit(JSON.stringify(c.options))}::jsonb, ${lit(JSON.stringify(js))}::jsonb), '')`,
      );
      expect(db).toBe(optTextOf(r, c.picks));
    });
});
