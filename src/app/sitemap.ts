import type { MetadataRoute } from "next";
import { env } from "@/lib/env";
import { getBuildStore } from "@/features/catalog/server";
import { gamesOf, pagesOf, rowsOf, servicesOf } from "@/features/catalog/lib/catalog";

export const dynamic = "force-static";
const visitor = { admin: false } as Parameters<typeof gamesOf>[1];

/** Every public page known at build time. Needs NEXT_PUBLIC_SITE_URL (set by the deploy workflow). */
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const base = (env.NEXT_PUBLIC_SITE_URL || "http://localhost:3000").replace(/\/?$/, "/");
  const b = await getBuildStore();
  const st = b.catalog;
  const at = (r: { updated_at?: string | null; created_at?: string | null }) =>
    r.updated_at || r.created_at || b.builtAt;
  const games = gamesOf(st, visitor);
  const out: MetadataRoute.Sitemap = [{ url: base, lastModified: b.builtAt, changeFrequency: "daily", priority: 1 }];
  for (const p of ["boosting/", "games/", "marketplace/", "sell/"])
    out.push({ url: base + p, lastModified: b.builtAt, changeFrequency: "daily", priority: 0.9 });
  for (const g of games) {
    out.push({ url: `${base}game/${g.data.slug}/`, lastModified: at(g), changeFrequency: "weekly", priority: 0.8 });
    for (const s of servicesOf(st, g.data.slug))
      out.push({ url: `${base}service/${s.id}/`, lastModified: at(s), changeFrequency: "weekly", priority: 0.6 });
  }
  for (const t of b.teams) out.push({ url: `${base}team/${t.slug}/`, changeFrequency: "weekly", priority: 0.5 });
  for (const p of pagesOf(st, visitor))
    out.push({ url: `${base}page/${p.data.slug}/`, lastModified: at(p), changeFrequency: "monthly", priority: 0.3 });
  if (rowsOf(st, "page").some((p) => p.visible))
    out.push({ url: `${base}pages/`, changeFrequency: "monthly", priority: 0.2 });
  return out;
}
