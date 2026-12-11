import type { Metadata } from "next";
import { SellPage } from "@/features/sell/SellPage";

export const metadata: Metadata = {
  title: "Sell on Gamer's House",
  description: "Apply to sell coins, items, accounts and top-ups on the Gamer's House marketplace at your own price.",
  alternates: { canonical: "sell/" },
};
export default function Page() {
  return <SellPage />;
}
