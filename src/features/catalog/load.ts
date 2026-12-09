// Turns raw item rows into the storefront state (legacy app.js ingest / withDefaults / seedState). Pure.
import seed from "@/data/seed.json";
import type { Catalog, ItemRow, SiteRow, Source } from "./types";

type RawRow = {
  id?: string;
  kind: string;
  data: unknown;
  visible?: boolean;
  sort_order?: number;
  [k: string]: unknown;
};
const emptyVal = (v: unknown) => v == null || v === "" || (Array.isArray(v) && !v.length);
const seedRows = (seed as { items: RawRow[] }).items;
export const seedSiteData = (): Record<string, unknown> =>
  (seedRows.find((i) => i.kind === "profile" || i.kind === "site")?.data as Record<string, unknown>) ?? {};

/** A site row saved by an older version may lack newer fields; fill every empty one from the built-in defaults. */
export function withDefaults(site: SiteRow | null): SiteRow {
  const base: Record<string, unknown> = { ...seedSiteData() };
  for (const [k, v] of Object.entries(site?.data ?? {})) if (!emptyVal(v)) base[k] = v;
  return site ? { ...site, data: base } : { id: "seed-site", kind: "site", visible: true, sort_order: 0, data: base };
}

export function ingest(rows: RawRow[], source: Source): Catalog {
  const sorted = [...rows].sort((a, b) => (a.sort_order ?? 0) - (b.sort_order ?? 0)) as unknown as ItemRow[];
  const site = (sorted.find((r) => r.kind === "site") as SiteRow | undefined) ?? null;
  return { source, site: withDefaults(site), items: sorted.filter((r) => r.kind !== "site") };
}

/** Built-in starter content: shown when the backend is off (source "seed") or the team has no rows yet ("empty"). */
export function seedCatalog(source: Source = "seed"): Catalog {
  let n = 0;
  return ingest(
    seedRows.map((i) => ({ ...i, kind: i.kind === "profile" ? "site" : i.kind, id: "seed-" + n++, visible: true })),
    source,
  );
}
/** The seed rows as they are inserted by "Import starter content". */
export const seedImportRows = () =>
  seedRows.map((i) => ({ kind: i.kind === "profile" ? "site" : i.kind, data: i.data, sort_order: i.sort_order ?? 0 }));
