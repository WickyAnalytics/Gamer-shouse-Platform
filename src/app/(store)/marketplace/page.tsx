import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { gamesOf, groupLeads, popularSort } from "@/features/catalog/lib/catalog";
import { MarketplacePage } from "@/features/homepage/MarketplacePage";

export const metadata: Metadata = {
  title: "Marketplace",
  description: "Coins, items, accounts and top-ups from sellers. Coming soon.",
  alternates: { canonical: "marketplace/" },
};
const visitor = { admin: false } as Parameters<typeof gamesOf>[1];

export default async function Page() {
  const st = (await getBuildStore()).catalog;
  const games = popularSort(st, groupLeads(st, visitor, gamesOf(st, visitor))).map((g) => g.data);
  return <MarketplacePage games={games} discord={(await getBuildStore()).catalog.site.data.discord ?? ""} />;
}
