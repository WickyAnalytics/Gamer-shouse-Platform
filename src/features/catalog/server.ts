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

export const getBuildStore = cache(async (): Promise<BuildStore> => {
  const builtAt = new Date().toISOString();
  const db = buildClient();
  if (!db)
    return { catalog: seedCatalog("seed"), teams: [], runs: [], reviews: null, boosters: [], builtAt, offline: true };
  try {
    const team = await reads.loadTeam(db);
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
      reads.loadTeams(db).catch(() => []),
      reads.loadRuns(db),
      db.rpc("reviews_public", { p_limit: 60 }).then((r) => (r.error ? null : r.data)), // eslint-disable-line no-restricted-syntax -- build-time read with the anon key
      db.rpc("boosters_public").then((r) => (r.error ? [] : ((r.data as unknown[]) ?? []))), // eslint-disable-line no-restricted-syntax -- build-time read with the anon key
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
  } catch (e) {
    console.warn(
      `[build] Supabase unreachable (${(e as Error).message}); pre-rendering the starter content. Pages update in the browser.`,
    );
    return { catalog: seedCatalog("seed"), teams: [], runs: [], reviews: null, boosters: [], builtAt, offline: true };
  }
});
