"use client";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { backendEnabled } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";
import * as reads from "@/lib/supabase/table-reads";
import { reviewsPublic, boostersPublic } from "@/lib/supabase/rpc/trust";
import { paymentConfig, type PayConfig } from "@/lib/supabase/rpc/payments";
import { useAuth } from "@/features/auth/store";
import { ingest, seedCatalog } from "./load";
import type { Catalog } from "./types";

// The live storefront state in the browser (legacy app.js load()). Fetched after the page shows, like before; signed-in
// staff get hidden rows too (row-level security decides). Pre-rendered pages show build-time data until this arrives.
export type Store = {
  catalog: Catalog;
  teams: reads.ListedTeam[];
  runs: reads.Row<"runs">[];
  reviews: unknown;
  boosters: unknown[];
  payConfig: PayConfig | null;
};

export const STORE_KEY = ["store"] as const;

async function loadStore(): Promise<Store> {
  if (!backendEnabled)
    return { catalog: seedCatalog("seed"), teams: [], runs: [], reviews: null, boosters: [], payConfig: null };
  const db = supabase();
  try {
    const auth = useAuth.getState();
    const team = auth.team ?? (await auth.loadTeam());
    if (!team)
      return {
        catalog: { ...seedCatalog("empty"), teamMissing: true },
        teams: [],
        runs: [],
        reviews: null,
        boosters: [],
        payConfig: null,
      };
    const [rows, teams, runs, reviews, boosters, payConfig] = await Promise.all([
      reads.loadItems(db, team.id),
      reads.loadTeams(db).catch(() => []),
      reads.loadRuns(db),
      reviewsPublic(60).catch(() => null),
      boostersPublic<unknown[]>().catch(() => null),
      paymentConfig().catch(() => null),
    ]);
    if (rows.length) return { catalog: ingest(rows, "db"), teams, runs, reviews, boosters: boosters ?? [], payConfig };
    return { catalog: seedCatalog("empty"), teams, runs, reviews: null, boosters: [], payConfig: null };
  } catch (e) {
    console.warn("Backend unavailable, showing starter content.", e);
    return { catalog: seedCatalog("empty"), teams: [], runs: [], reviews: null, boosters: [], payConfig: null };
  }
}

/** Live store; keyed by the signed-in user so staff see hidden rows right after signing in. */
export function useStore() {
  const uid = useAuth((s) => s.session?.user.id ?? null);
  const ready = useAuth((s) => s.ready);
  // keep showing the previous store while the signed-in one loads (an open checkout must not close on sign-in), but
  // never an editor's hidden rows after signing out
  return useQuery({ queryKey: [...STORE_KEY, uid], queryFn: loadStore, enabled: ready, staleTime: 60_000, placeholderData: (prev) => (uid ? prev : undefined) });
}

/** After an edit: load everything again (legacy reload()). */
export function useReloadStore() {
  const qc = useQueryClient();
  return () => qc.invalidateQueries({ queryKey: STORE_KEY });
}
