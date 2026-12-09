// Pure catalog helpers (legacy render.js): which games, categories, services and pages a visitor may see,
// popular order, deal tabs, sorting and filters. No React, no I/O; unit-tested in tests/unit.
import { num } from "@/features/pricing/lib/money";
import { unitPrice, type Picks } from "@/features/pricing/lib/options";
import type {
  Catalog,
  CategoryRow,
  GameData,
  GameRow,
  ItemRow,
  Kind,
  PageRow,
  RowOf,
  ServiceRow,
  ViewCtx,
} from "../types";

const lc = (v: unknown) =>
  String(v ?? "")
    .trim()
    .toLowerCase();
export const slugify = (s: unknown) =>
  String(s ?? "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "") || "game";

/** "Title | text" lines → [{a, b}] (lines without a title are skipped). */
export const pairs = (arr: ReadonlyArray<unknown> | null | undefined) =>
  (arr ?? [])
    .map((l) => {
      const [a = "", ...b] = String(l).split("|");
      return { a: a.trim(), b: b.join("|").trim() };
    })
    .filter((x) => x.a);

export const rowsOf = <K extends Kind>(st: Pick<Catalog, "items">, kind: K): RowOf<K>[] =>
  st.items.filter((r): r is RowOf<K> => r.kind === kind);
const shown = <K extends Kind>(st: Pick<Catalog, "items">, ctx: ViewCtx, kind: K) =>
  rowsOf(st, kind).filter((r) => r.visible || ctx.admin);

export const gamesOf = (st: Pick<Catalog, "items">, ctx: ViewCtx): GameRow[] => shown(st, ctx, "game");
/** Games with the same "group" (e.g. the World of Warcraft versions) share one home card and get a version switcher. */
export const groupOf = (st: Pick<Catalog, "items">, ctx: ViewCtx, g: GameRow): GameRow[] => {
  const k = lc(g.data.group);
  return k ? gamesOf(st, ctx).filter((x) => lc(x.data.group) === k) : [g];
};

// ── categories are real, editable rows; services point at them by name ──
export const catRows = (st: Pick<Catalog, "items">, slug: string): CategoryRow[] =>
  rowsOf(st, "category").filter((r) => r.data.game === slug);
export function categoryList(st: Pick<Catalog, "items">, slug: string, admin = false): CategoryRow[] {
  const rows = catRows(st, slug);
  const known = new Set(rows.map((r) => r.data.name));
  const extra = [
    ...new Set(
      rowsOf(st, "service")
        .filter((r) => r.data.game === slug)
        .map((r) => r.data.category || "Other"),
    ),
  ]
    .filter((n) => !known.has(n))
    .map((n): CategoryRow => ({
      id: "",
      kind: "category",
      visible: true,
      derived: true,
      sort_order: 0,
      data: { game: slug, name: n },
    }));
  return [...rows, ...extra].filter((r) => r.visible || admin);
}
export const categoryNames = (st: Pick<Catalog, "items">, slug: string, admin = false) =>
  categoryList(st, slug, admin).map((r) => r.data.name ?? "");
export function servicesOf(st: Pick<Catalog, "items">, slug: string, admin = false): ServiceRow[] {
  const hiddenCats = new Set(
    catRows(st, slug)
      .filter((r) => !r.visible)
      .map((r) => r.data.name),
  );
  return rowsOf(st, "service").filter(
    (r) => r.data.game === slug && (admin || (r.visible && !hiddenCats.has(r.data.category || "Other"))),
  );
}
export const fromPrice = (st: Pick<Catalog, "items">, slug: string): number | null => {
  const p = servicesOf(st, slug)
    .map((r) => num(r.data.price))
    .filter((n): n is number => n !== null);
  return p.length ? Math.min(...p) : null;
};

/** One card per group on the home page: the version with the most services (ties: the first one). */
export const groupLeads = (st: Pick<Catalog, "items">, ctx: ViewCtx, games: GameRow[]): GameRow[] => {
  if (ctx.admin) return games;
  const best: Record<string, { g: GameRow; n: number }> = {};
  for (const g of games) {
    const k = lc(g.data.group);
    if (!k) continue;
    const n = servicesOf(st, g.data.slug).length;
    if (!best[k] || n > best[k].n) best[k] = { g, n };
  }
  return games.filter((g) => {
    const k = lc(g.data.group);
    return !k || best[k]?.g === g;
  });
};
const hotBadge = (d: GameData) => (/hot/i.test(d.badge || "") ? 1 : 0);
/** Priority (1 = first), then HOT badge, then most services. */
export const popularSort = (st: Pick<Catalog, "items">, list: GameRow[]): GameRow[] =>
  [...list].sort(
    (a, b) =>
      (+(a.data.priority ?? "") || 99) - (+(b.data.priority ?? "") || 99) ||
      hotBadge(b.data) - hotBadge(a.data) ||
      servicesOf(st, b.data.slug).length - servicesOf(st, a.data.slug).length,
  );

// ── pages (legal, guarantee) ──
export const pagesOf = (st: Pick<Catalog, "items">, ctx?: ViewCtx | null): PageRow[] =>
  rowsOf(st, "page").filter((r) => r.visible || !!ctx?.admin);
export const pageBySlug = (st: Pick<Catalog, "items">, slug: string, ctx?: ViewCtx | null) =>
  pagesOf(st, ctx).find((r) => r.data.slug === slug);

// ── deals panel: quick-add list next to the service cards ──
export const isBundle = (r: ServiceRow) =>
  /bundle|package|deal|pack\b/i.test((r.data.category || "") + " " + (r.data.title ?? ""));
export function dealTabs(st: Pick<Catalog, "items">, g: GameRow): Array<[string, string]> {
  const all = servicesOf(st, g.data.slug).filter((r) => num(r.data.price) !== null);
  const t: Array<[string, string]> = [["pop", "Popular"]];
  if (all.some(isBundle)) t.push(["bundles", "Bundles"]);
  const counts: Record<string, number> = {};
  all
    .filter((r) => !isBundle(r))
    .forEach((r) => {
      const c = r.data.category || "Other";
      counts[c] = (counts[c] || 0) + 1;
    });
  Object.entries(counts)
    .sort((a, b) => b[1] - a[1])
    .slice(0, 3)
    .forEach(([c]) => t.push(["c:" + c, c]));
  return t;
}
/** Up to 7 rows for the deals panel: HOT first, then cheapest. */
export function dealRows(st: Pick<Catalog, "items">, g: GameRow, picks: Record<string, Picks>, deal: string) {
  const all = servicesOf(st, g.data.slug).filter((r) => unitPrice(r, picks[r.id]) !== null);
  const tabs = dealTabs(st, g);
  const cur = tabs.some((t) => t[0] === deal) ? deal : "pop";
  const pool =
    cur === "bundles"
      ? all.filter(isBundle)
      : cur.startsWith("c:")
        ? all.filter((r) => (r.data.category || "Other") === cur.slice(2))
        : all;
  const hot = pool.filter((r) => r.data.hot);
  const rest = pool.filter((r) => !r.data.hot).sort((a, b) => (unitPrice(a, []) ?? 0) - (unitPrice(b, []) ?? 0));
  return { all, tabs, deal: cur, rows: [...hot, ...rest].slice(0, 7) };
}

// ── game page tools ──
/** Run types (e.g. AION 2: Full Clear, High Speed Run) that at least one service is tagged with. */
export const runTypes = (d: GameData, svcs: ServiceRow[]) =>
  (d.run_types ?? []).filter((t) => svcs.some((r) => (r.data.tags ?? []).includes(t)));
/** "15–30 min", "1-2 h", "2 days" → minutes (the first number counts); null when there is no time in it. */
export function etaMin(t: unknown): number | null {
  const m = String(t ?? "").match(
    /(\d+(?:[.,]\d+)?)\s*(?:[–-]\s*\d+(?:[.,]\d+)?\s*)?(minutes?|mins?|m\b|hours?|hrs?|h\b|days?|d\b|weeks?|w\b)/i,
  );
  if (!m) return null;
  const n = parseFloat(m[1]!.replace(",", "."));
  const u = m[2]!.toLowerCase()[0];
  return n * (u === "m" ? 1 : u === "h" ? 60 : u === "d" ? 1440 : 10080);
}
export const isQuick = (r: ServiceRow) => {
  const e = etaMin(r.data.eta);
  return !!r.data.quick || (e !== null && e <= 30);
};
/** Selfplay / Piloted: read from the service options (e.g. "Mode: Piloted | Selfplay") or tags. */
export const modesOf = (r: ServiceRow): Array<"selfplay" | "piloted"> => {
  const t = JSON.stringify([r.data.options ?? [], r.data.tags ?? []]).toLowerCase();
  return (["selfplay", "piloted"] as const).filter(
    (m) => t.includes(m) || (m === "selfplay" && t.includes("self-play")),
  );
};
export const SORTS = [
  ["pop", "Popular"],
  ["low", "Price: low to high"],
  ["high", "Price: high to low"],
  ["fast", "Fastest start"],
] as const;
export type Sort = (typeof SORTS)[number][0];
export function sortServices(rows: ServiceRow[], sort: string): ServiceRow[] {
  const pr = (r: ServiceRow) => num(r.data.price);
  const list = [...rows];
  if (sort === "pop") return list.sort((a, b) => Number(!!b.data.hot) - Number(!!a.data.hot));
  if (sort === "low" || sort === "high")
    return list.sort(
      (a, b) =>
        Number(pr(a) === null) - Number(pr(b) === null) ||
        (sort === "low" ? (pr(a) ?? 0) - (pr(b) ?? 0) : (pr(b) ?? 0) - (pr(a) ?? 0)),
    );
  if (sort === "fast") return list.sort((a, b) => (etaMin(a.data.eta) ?? 1e9) - (etaMin(b.data.eta) ?? 1e9));
  return list;
}
export type ListView = { cat: string; q: string; tag: string; sort: string; mode: string };
/** Does a service match the game page filters (run type, mode, search words)? */
export const matchService = (r: ServiceRow, { q, tag, mode }: Pick<ListView, "q" | "tag" | "mode">) => {
  const ql = (q || "").toLowerCase();
  return (
    (!tag || (r.data.tags ?? []).includes(tag)) &&
    (!mode || modesOf(r).includes(mode as "selfplay" | "piloted")) &&
    (!ql ||
      JSON.stringify([
        r.data.title,
        r.data.category,
        r.data.summary,
        r.data.notes,
        r.data.includes,
        r.data.badge,
        r.data.tags,
      ])
        .toLowerCase()
        .includes(ql))
  );
};

/** "You may also like": other versions of this game first, then popular games. */
export function moreGames(st: Pick<Catalog, "items">, g: GameRow): GameRow[] {
  const vis = gamesOf(st, { admin: false }).filter((x) => x.visible && x.id !== g.id);
  const k = lc(g.data.group);
  const same = k ? vis.filter((x) => lc(x.data.group) === k) : [];
  const rest = popularSort(
    st,
    groupLeads(
      st,
      { admin: false },
      vis.filter((x) => !same.includes(x)),
    ),
  );
  return [...same, ...rest].slice(0, 4);
}

export const isItem = (x: unknown): x is ItemRow => !!x && typeof x === "object" && "kind" in x && "data" in x;

/** Does a team offer this game? A team with no games listed offers all of them (legacy render.teamOffers). */
export const teamOffers = (t: { games?: string[] | null }, slug: string) => !(t.games ?? []).length || (t.games ?? []).some((x) => slugify(x) === slug);
