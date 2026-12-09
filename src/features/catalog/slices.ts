// What each pre-rendered page needs from the build-time store, so a page's HTML doesn't carry the whole catalog.
// The browser swaps in the full live store once it has loaded (useView).
import type { BuildStore } from "./server";
import type { PageSeed } from "./use-view";
import type { ItemRow } from "./types";

const seedOf = (b: BuildStore, items: ItemRow[], extra: Partial<PageSeed> = {}): PageSeed => ({
  catalog: { ...b.catalog, items },
  teams: b.teams,
  runs: [],
  reviews: null,
  boosters: [],
  ...extra,
});
// page bodies are long and only the page itself shows them; other pages only need title/slug/footer flags
const lightPage = (r: ItemRow): ItemRow => (r.kind === "page" ? { ...r, data: { ...r.data, body: "" } } : r);

export const homeSeed = (b: BuildStore) =>
  seedOf(
    b,
    b.catalog.items.filter((r) => r.kind !== "category").map(lightPage),
    { runs: b.runs, reviews: b.reviews, boosters: b.boosters },
  );

export const gameSeed = (b: BuildStore, slug: string) =>
  seedOf(
    b,
    b.catalog.items.filter((r) => r.kind === "game" || r.kind === "review" || ((r.kind === "service" || r.kind === "category") && (r.data as { game?: string }).game === slug)).map(lightPage),
    { runs: b.runs.filter((r) => (r as { game?: string }).game === slug) },
  );

/** Service pages also show related services of the same game and reviews. */
export const serviceSeed = gameSeed;

export const pageSeed = (b: BuildStore, slug: string) =>
  seedOf(
    b,
    b.catalog.items.filter((r) => r.kind === "game" || (r.kind === "page" && r.data.slug === slug)),
  );

export const gamesSeed = (b: BuildStore) => seedOf(b, b.catalog.items.filter((r) => r.kind === "game" || r.kind === "service"));

/** The pages list: titles and slugs only. */
export const pagesSeed = (b: BuildStore) => seedOf(b, b.catalog.items.filter((r) => r.kind === "page").map(lightPage));
