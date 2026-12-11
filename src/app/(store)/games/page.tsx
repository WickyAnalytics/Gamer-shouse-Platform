import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { homeSeed } from "@/features/catalog/slices";
import { GamesPage } from "@/features/homepage/GamesPage";

export const metadata: Metadata = {
  title: "All games",
  description: "Every game we boost, each with its own price list.",
  alternates: { canonical: "games/" },
};
export default async function Page() {
  return <GamesPage seed={homeSeed(await getBuildStore())} />;
}
