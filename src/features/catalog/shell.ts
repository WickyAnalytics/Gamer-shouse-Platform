// The small slice of the catalog every page's header and footer need, pre-rendered at build time.
import type { Catalog, GameRow, PageRow, SiteData } from "./types";
import type { ListedTeam } from "@/lib/supabase/table-reads";
import { rowsOf, servicesOf } from "./lib/catalog";

export type ShellGame = Pick<GameRow, "id" | "kind" | "visible" | "sort_order"> & {
  data: Pick<GameRow["data"], "slug" | "name" | "icon" | "badge" | "accent" | "group" | "priority" | "tagline">;
  services: number; // how many visible services (for "Popular" order)
};
export type ShellData = {
  site: SiteData;
  games: ShellGame[];
  footerPages: Array<Pick<PageRow["data"], "slug" | "title">>;
  cookiesPage: boolean;
  teams: Array<Pick<ListedTeam, "slug" | "name" | "tagline" | "games" | "listed">>;
};

export function shellOf(st: Catalog, teams: ListedTeam[] = [], admin = false): ShellData {
  return {
    site: st.site.data,
    games: rowsOf(st, "game")
      .filter((g) => g.visible || admin)
      .map((g) => ({
        id: g.id,
        kind: g.kind,
        visible: g.visible,
        sort_order: g.sort_order,
        services: servicesOf(st, g.data.slug).length,
        data: {
          slug: g.data.slug,
          name: g.data.name,
          icon: g.data.icon,
          badge: g.data.badge,
          accent: g.data.accent,
          group: g.data.group,
          priority: g.data.priority,
          tagline: g.data.tagline,
        },
      })),
    footerPages: rowsOf(st, "page")
      .filter((r) => r.visible && r.data.footer)
      .map((r) => ({ slug: r.data.slug, title: r.data.title })),
    cookiesPage: rowsOf(st, "page").some((r) => r.visible && r.data.slug === "cookies"),
    teams: teams
      .filter((t) => t.listed || admin)
      .map((t) => ({ slug: t.slug, name: t.name, tagline: t.tagline, games: t.games, listed: t.listed })),
  };
}
