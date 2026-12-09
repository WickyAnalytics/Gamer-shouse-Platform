import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import type { BoosterCard } from "@/features/trust/types";
import { BoosterPage } from "@/features/trust/Profiles";

type P = { params: Promise<{ slug: string }> };
export const dynamicParams = false;
const list = async () => ((await getBuildStore()).boosters as BoosterCard[]).filter((b) => b?.slug);
// Public booster profiles known at build time; the page content loads live from booster_profile.
export async function generateStaticParams() {
  const b = await list();
  return b.length ? b.map((x) => ({ slug: x.slug })) : [{ slug: "none" }];
}
export async function generateMetadata({ params }: P): Promise<Metadata> {
  const { slug } = await params;
  const b = (await list()).find((x) => x.slug === slug);
  if (!b) return { title: "Booster", robots: { index: false } };
  const description = [b.roles, (b.games || []).slice(0, 3).join(", ")].filter(Boolean).join(" · ") || `${b.name}: booster profile and reviews.`;
  return { title: b.name, description, alternates: { canonical: `booster/${slug}/` } };
}
export default async function Page({ params }: P) {
  const { slug } = await params;
  return <BoosterPage key={slug} slug={slug} />;
}
