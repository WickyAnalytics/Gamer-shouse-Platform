import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { pagesSeed } from "@/features/catalog/slices";
import { PagesList } from "@/features/pages/LegalPage";

export const metadata: Metadata = { title: "Pages", description: "Guarantee, terms and policies.", alternates: { canonical: "pages/" } };
export default async function Page() {
  return <PagesList seed={pagesSeed(await getBuildStore())} />;
}
