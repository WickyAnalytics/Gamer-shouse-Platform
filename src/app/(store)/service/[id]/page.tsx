import type { Metadata } from "next";
import { getBuildStore } from "@/features/catalog/server";
import { serviceSeed } from "@/features/catalog/slices";
import { num } from "@/features/pricing";
import { money } from "@/features/pricing/lib/money";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { ServicePage } from "@/features/product/ServicePage";

type P = { params: Promise<{ id: string }> };
export const dynamicParams = false;
export async function generateStaticParams() {
  const s = rowsOf((await getBuildStore()).catalog, "service").filter((r) => r.visible);
  return s.length ? s.map((r) => ({ id: r.id })) : [{ id: "none" }];
}
const find = async (id: string) => {
  const st = (await getBuildStore()).catalog;
  const r = rowsOf(st, "service").find((x) => x.id === id);
  const g = r && rowsOf(st, "game").find((x) => x.data.slug === r.data.game);
  return { r, g };
};

export async function generateMetadata({ params }: P): Promise<Metadata> {
  const { id } = await params;
  const { r, g } = await find(id);
  if (!r || !g) return { title: "Service not found", robots: { index: false } };
  const p = num(r.data.price);
  const description = r.data.summary || `${r.data.title} for ${g.data.name}${p !== null ? `, from ${money(p)}` : ""}. Played by hand by our boosters.`;
  return { title: `${r.data.title} · ${g.data.name}`, description, alternates: { canonical: `service/${id}/` }, openGraph: { title: r.data.title, description } };
}

export default async function Page({ params }: P) {
  const { id } = await params;
  const { r } = await find(id);
  return <ServicePage key={id} seed={serviceSeed(await getBuildStore(), r?.data.game ?? "")} id={id} />;
}
