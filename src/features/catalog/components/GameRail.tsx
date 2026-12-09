import Link from "next/link";
import { AdminIcon } from "@/components/ui/Media";
import { color } from "@/lib/color";
import { routes } from "@/lib/routes";
import { gamesOf } from "../lib/catalog";
import type { Catalog, ViewCtx } from "../types";

/** Game switcher pills under the header on game and service pages (legacy render.renderRail). */
export function GameRail({ st, ctx, cur = "" }: { st: Pick<Catalog, "items">; ctx: ViewCtx; cur?: string }) {
  const games = gamesOf(st, ctx).filter((g) => g.visible || ctx.admin);
  if (!games.length) return null;
  return (
    <div id="rail" className="rail-wrap">
      <div className="wrap">
        <nav className="rail" aria-label="Games">
          {games.map((r) => {
            const d = r.data;
            return (
              <Link key={r.id} className={cur === d.slug ? "pill-g on" : "pill-g"} href={routes.game(d.slug)} style={{ ["--g" as string]: color(d.accent) }}>
                {d.badge ? <em className="bdg">{d.badge}</em> : null}
                {d.icon ? <AdminIcon value={d.icon} className="pg-ico" /> : <span className="pg-mono">{(d.name || "?").slice(0, 2)}</span>}
                <span>{d.name}</span>
              </Link>
            );
          })}
        </nav>
      </div>
    </div>
  );
}
