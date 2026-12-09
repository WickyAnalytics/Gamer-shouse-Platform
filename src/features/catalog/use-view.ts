"use client";
import { useStore, type Store } from "./use-store";
import { useCtx, type Ctx } from "@/features/auth/use-ctx";
import type { BoosterCard, ReviewsPublic } from "@/features/trust/types";
import type { Run } from "@/features/runs/lib/runs";
import type { Catalog } from "./types";

/** What a page renders from: the catalog plus teams, runs, reviews and boosters (legacy app.js `state`). */
export type View = {
  catalog: Catalog;
  items: Catalog["items"];
  teams: Store["teams"];
  runs: Run[];
  reviews: ReviewsPublic | null;
  boosters: BoosterCard[];
  payConfig: Store["payConfig"];
};
export type PageSeed = Pick<Store, "catalog" | "teams" | "runs" | "reviews" | "boosters">;

const toView = (s: PageSeed & { payConfig?: Store["payConfig"] }): View => ({
  catalog: s.catalog,
  items: s.catalog.items,
  teams: s.teams,
  runs: s.runs as unknown as Run[],
  reviews: (s.reviews as ReviewsPublic | null) ?? null,
  boosters: (s.boosters as BoosterCard[]) ?? [],
  payConfig: s.payConfig ?? null,
});

/** The build-time slice first (so the pre-rendered HTML and the first browser render match), then the live store. */
export function useView(seed: PageSeed): { v: View; ctx: Ctx; live: boolean } {
  const live = useStore().data;
  const ctx = useCtx();
  return { v: toView(live ?? seed), ctx, live: !!live };
}
