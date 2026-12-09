import Link from "next/link";
import { AdminIcon } from "@/components/ui/Media";
import { color } from "@/lib/color";
import { mediaUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { pmoney, type Currency } from "@/features/pricing";
import { ItemTools } from "@/features/admin/slots";
import { fromPrice, groupOf, servicesOf } from "../lib/catalog";
import type { Catalog, GameRow, ViewCtx } from "../types";
import { GameArt } from "./GameArt";
import { HiddenBadge } from "./SectionHead";

/** A game tile with art, status, service count and "from" price (legacy render.renderGameCard). */
export function GameCard({ st, r, ctx, first = true, last = true, cur, hidden }: { st: Pick<Catalog, "items">; r: GameRow; ctx: ViewCtx; first?: boolean; last?: boolean; cur: Currency; hidden?: boolean }) {
  const d = r.data,
    n = servicesOf(st, d.slug).length,
    p = fromPrice(st, d.slug),
    soon = d.status === "Coming soon";
  const vers = ctx.admin ? [] : groupOf(st, ctx, r).filter((x) => x.visible),
    names = vers.map((x) => x.data.name).join(" ").toLowerCase();
  const cover = mediaUrl(d.cover);
  return (
    <article hidden={hidden} className={r.visible ? "game" : "game is-hidden"} data-name={`${d.name || ""} ${d.group || ""} ${names}`.toLowerCase()} style={{ ["--g" as string]: color(d.accent) }}>
      <Link className="game-link" href={routes.game(d.slug)}>
        <div className={d.icon ? "cover has-ic" : "cover"} style={cover ? { backgroundImage: `url('${cover}')` } : undefined}>
          {cover ? null : <GameArt d={d} />}
          <span className="mono" aria-hidden="true">
            {(d.name || "?").slice(0, 2)}
          </span>
          <AdminIcon value={d.icon} className="g-ico-big" />
          <span className={soon ? "st soon" : "st live"}>{d.status || "Live"}</span>
          {d.badge ? <span className="gbadge">{d.badge}</span> : null}
        </div>
        <div className="gbody">
          <h3>
            {d.name} <HiddenBadge row={r} />
          </h3>
          <p>{d.tagline}</p>
          <div className="meta">
            {vers.length > 1 && <span>{vers.length} versions</span>}
            {n ? <span>{n} services</span> : null}
            {p !== null && <span>from {pmoney(p, cur)}</span>}
            {!n && <span>Prices coming soon</span>}
          </div>
        </div>
      </Link>
      <ItemTools row={r} first={first} last={last} />
    </article>
  );
}
