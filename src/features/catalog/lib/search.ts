// Global search: games, services and teams, instant (legacy shell.searchAll). Pure.
import { gamesOf, servicesOf } from "./catalog";
import type { Catalog, GameRow, ServiceRow, ViewCtx } from "../types";

type TeamLike = {
  slug: string;
  name: string;
  tagline?: string | null;
  games?: string[] | null;
  listed?: boolean | null;
};
export type SearchResult<T extends TeamLike = TeamLike> = {
  g: GameRow[];
  s: ServiceRow[];
  t: T[];
  byslug: Record<string, GameRow>;
};

const lc = (s: unknown) =>
  String(s ?? "")
    .trim()
    .toLowerCase();
export function searchAll<T extends TeamLike>(
  st: Pick<Catalog, "items">,
  ctx: ViewCtx,
  teams: T[] | null | undefined,
  q: string,
): SearchResult<T> | null {
  const ql = lc(q);
  if (ql.length < 2) return null;
  const words = ql.split(/\s+/);
  const hit = (t: string) => {
    const x = lc(t);
    return words.every((w) => x.includes(w));
  };
  const games = gamesOf(st, ctx);
  const byslug = Object.fromEntries(games.map((g) => [g.data.slug, g]));
  const g = games.filter((x) => hit(`${x.data.name} ${x.data.group || ""} ${x.data.tagline || ""}`)).slice(0, 5);
  const s = games
    .flatMap((x) => servicesOf(st, x.data.slug, ctx.admin))
    .filter(
      (r) =>
        byslug[r.data.game] &&
        hit(`${r.data.title} ${r.data.category || ""} ${byslug[r.data.game]!.data.name} ${r.data.summary || ""}`),
    )
    .slice(0, 7);
  const t = (teams ?? [])
    .filter((x) => (x.listed || ctx.admin) && hit(`${x.name} ${x.tagline || ""} ${(x.games ?? []).join(" ")}`))
    .slice(0, 4);
  return { g, s, t, byslug };
}
