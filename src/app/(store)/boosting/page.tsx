import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { homeSeed } from "@/features/catalog/slices";
import { BoostingPage } from "@/features/homepage/BoostingPage";

export const metadata: Metadata = {
  title: "Boosting",
  description: "Real players level, rank and farm for you. Pay first, then track every step.",
  alternates: { canonical: "boosting/" },
};
export default async function Page() {
  return <BoostingPage seed={homeSeed(await getBuildStore())} />;
}
