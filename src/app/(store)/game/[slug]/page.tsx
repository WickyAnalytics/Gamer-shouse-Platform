import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { gameSeed } from "@/features/catalog/slices";
import { rowsOf, servicesOf } from "@/features/catalog/lib/catalog";
import { GamePage } from "@/features/game/GamePage";
import { mediaUrl } from "@/lib/url";

type P = { params: Promise<{ slug: string }> };
// Pages for every public game at build time. A game added later is still shown: GitHub Pages answers unknown
// addresses with 404.html, and that page draws game, service, team and profile pages from the live store.
export const dynamicParams = false;
export async function generateStaticParams() {
  const games = rowsOf((await getBuildStore()).catalog, "game").filter((g) => g.visible);
  return games.length ? games.map((g) => ({ slug: g.data.slug })) : [{ slug: "aion-2" }];
}

export async function generateMetadata({ params }: P): Promise<Metadata> {
  const { slug } = await params;
  const st = (await getBuildStore()).catalog;
  const g = rowsOf(st, "game").find((x) => x.data.slug === slug);
  if (!g) return { title: "Game not found", robots: { index: false } };
  const n = servicesOf(st, slug).length;
  const description = g.data.description || g.data.tagline || `${g.data.name} boosting by real players${n ? `: ${n} services with clear prices` : ""}.`;
  const img = mediaUrl(g.data.banner || g.data.cover);
  return {
    title: `${g.data.name} boosting`,
    description,
    alternates: { canonical: `game/${slug}/` },
    openGraph: { title: `${g.data.name} boosting`, description, ...(img && /^https?:/.test(img) ? { images: [img] } : {}) },
  };
}

export default async function Page({ params }: P) {
  const { slug } = await params;
  return <GamePage key={slug} seed={gameSeed(await getBuildStore(), slug)} slug={slug} />;
}
