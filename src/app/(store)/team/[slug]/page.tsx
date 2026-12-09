import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { gamesSeed } from "@/features/catalog/slices";
import { TeamPage } from "@/features/trust/Profiles";

type P = { params: Promise<{ slug: string }> };
export const dynamicParams = false;
// Listed teams are known at build time; the profile itself (members, stats, reviews) loads live from team_profile.
export async function generateStaticParams() {
  const t = (await getBuildStore()).teams;
  return t.length ? t.map((x) => ({ slug: x.slug })) : [{ slug: "none" }];
}
export async function generateMetadata({ params }: P): Promise<Metadata> {
  const { slug } = await params;
  const t = (await getBuildStore()).teams.find((x) => x.slug === slug);
  if (!t) return { title: "Team", robots: { index: false } };
  const description = t.tagline || t.description?.slice(0, 155) || `${t.name}: boosters, reviews and price lists.`;
  return { title: t.name, description, alternates: { canonical: `team/${slug}/` }, openGraph: { title: t.name, description } };
}
export default async function Page({ params }: P) {
  const { slug } = await params;
  return <TeamPage key={slug} seed={gamesSeed(await getBuildStore())} slug={slug} />;
}
