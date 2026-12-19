import "server-only";
import { cache } from "react";
import { buildClient } from "@/lib/supabase/build-client";
import * as reads from "@/lib/supabase/table-reads";
import { ingest, seedCatalog } from "./load";
import type { Catalog } from "./types";
import type { Row } from "@/lib/supabase/table-reads";

// Build-time data for pre-rendering public pages. Anon key only: exactly what any visitor can read (visible catalog
// rows, listed teams, upcoming visible runs, published reviews and booster profiles). Never order or payment data.
export type BuildStore = {
  catalog: Catalog;
  teams: reads.ListedTeam[];
  runs: Row<"runs">[];
  reviews: unknown;
  boosters: unknown[];
  builtAt: string;
  offline: boolean; // true when Supabase could not be reached and the starter content was used
};

// GitHub's build publishes what it makes, so there a failed read must stop the build: the starter content would go live
// as if it were the shop's own (the site already online stays as it is). Elsewhere the fallback keeps work possible
// without a database. STRICT_BUILD=1 asks for the same strictness on your own machine.
const strict = () => process.env.CI === "true" || process.env.STRICT_BUILD === "1";
const TRIES = 3;

export const getBuildStore = cache(async (): Promise<BuildStore> => {
  const builtAt = new Date().toISOString();
  const starter = (): BuildStore => ({
    catalog: seedCatalog("seed"),
    teams: [],
    runs: [],
    reviews: null,
    boosters: [],
    builtAt,
    offline: true,
  });
  const db = buildClient();
  if (!db) {
    if (strict())
      throw new Error(
        "[build] NEXT_PUBLIC_SUPABASE_URL or NEXT_PUBLIC_SUPABASE_ANON_KEY is not set (GitHub: Settings > Secrets and variables > Actions > Variables)",
      );
    return starter();
  }
  // a failed read of an optional list: tolerated while developing, fatal when the result is published
  const optional = <T>(empty: T, error: { message: string }): T => {
    if (strict()) throw new Error(error.message);
    return empty;
  };
  const read = async (): Promise<BuildStore> => {
    const team = await reads.loadTeam(db);
    if (!team && strict()) throw new Error("the shop's team was not found in the database");
    if (!team)
      return {
        catalog: { ...seedCatalog("empty"), teamMissing: true },
        teams: [],
        runs: [],
        reviews: null,
        boosters: [],
        builtAt,
        offline: false,
      };
    const [items, teams, runs, reviews, boosters] = await Promise.all([
      reads.loadItems(db, team.id),
      reads.loadTeams(db).catch((e: Error) => optional([], e)),
      reads.loadRuns(db),
      db.rpc("reviews_public", { p_limit: 60 }).then((r) => (r.error ? optional(null, r.error) : r.data)), // eslint-disable-line no-restricted-syntax -- build-time read with the anon key
      db.rpc("boosters_public").then((r) => (r.error ? optional([], r.error) : ((r.data as unknown[]) ?? []))), // eslint-disable-line no-restricted-syntax -- build-time read with the anon key
    ]);
    // Only rows a visitor may see go into the pages (the anon key can't read hidden ones anyway; this is a second fence).
    const visible = items.filter((r) => r.visible);
    const catalog = visible.length ? ingest(visible, "db") : seedCatalog("empty");
    return {
      catalog,
      teams: teams.filter((t) => t.listed),
      runs: runs.filter((r) => (r as { visible?: boolean }).visible !== false),
      reviews,
      boosters,
      builtAt,
      offline: false,
    };
  };
  for (let attempt = 1; ; attempt++) {
    try {
      return await read();
    } catch (e) {
      const why = (e as Error).message;
      if (attempt < TRIES) {
        await new Promise((r) => setTimeout(r, attempt * 2000));
        continue;
      }
      if (strict()) throw new Error(`[build] could not read the shop from Supabase after ${TRIES} tries: ${why}`);
      console.warn(`[build] Supabase unreachable (${why}); pre-rendering the starter content. Pages update in the browser.`);
      return starter();
    }
  }
});
