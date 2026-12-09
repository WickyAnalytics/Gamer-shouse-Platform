import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { pageSeed } from "@/features/catalog/slices";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { LegalPage } from "@/features/pages/LegalPage";

type P = { params: Promise<{ slug: string }> };
export const dynamicParams = false;
export async function generateStaticParams() {
  // hidden draft pages get a pre-rendered shell too, so admins can open them; visitors see "Page not found"
  const p = rowsOf((await getBuildStore()).catalog, "page");
  return p.length ? p.map((r) => ({ slug: r.data.slug })) : [{ slug: "none" }];
}
const plain = (md: unknown) =>
  String(md || "")
    .replace(/[#*_`>[\]()-]+/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 155);

export async function generateMetadata({ params }: P): Promise<Metadata> {
  const { slug } = await params;
  const r = rowsOf((await getBuildStore()).catalog, "page").find((x) => x.data.slug === slug);
  if (!r || !r.visible) return { title: "Page not found", robots: { index: false } };
  return { title: r.data.title, description: plain(r.data.body) || undefined, alternates: { canonical: `page/${slug}/` } };
}

export default async function Page({ params }: P) {
  const { slug } = await params;
  return <LegalPage key={slug} seed={pageSeed(await getBuildStore(), slug)} slug={slug} />;
}
