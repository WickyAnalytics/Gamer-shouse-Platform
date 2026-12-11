import type { Metadata } from "next";
import { MarketplacePage } from "@/features/homepage/MarketplacePage";

export const metadata: Metadata = {
  title: "Marketplace",
  description: "Coins, items and accounts sold by the house. Coming soon.",
  alternates: { canonical: "marketplace/" },
};
export default function Page() {
  return <MarketplacePage />;
}
