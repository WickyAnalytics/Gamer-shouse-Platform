"use client";
import Link from "next/link";
import { Accordion } from "@/components/ui/Accordion";
import { TabBar } from "@/components/ui/Tabs";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { routes } from "@/lib/routes";
import { num, pmoney, unitPrice, type Currency } from "@/features/pricing";
import { dealRows, groupOf, isQuick, moreGames, pairs } from "@/features/catalog/lib/catalog";
import { GameCard } from "@/features/catalog/components/GameCard";
import { cartLines, cartSum, totalText } from "@/features/cart/lib/cart";
import type { Catalog, GameRow, ServiceRow, ViewCtx } from "@/features/catalog/types";
import type { Run } from "@/features/runs/lib/runs";
import type { CartOps, PickOps } from "./ServiceList";

type St = Pick<Catalog, "items">;

/** Featured deals: quick-add list next to the service cards (legacy render.renderDeals). */
export function Deals({ st, g, deal, setDeal, cart, picks, cur }: { st: St; g: GameRow; deal: string; setDeal: (d: string) => void; cart: CartOps; picks: PickOps; cur: Currency }) {
  const allPicks = new Proxy({}, { get: (_t, id: string) => picks.of(id) }) as Record<string, unknown[]>;
  const d = dealRows(st, g, allPicks, deal);
  if (!d.all.length) return null;
  return (
    <aside className="deals" aria-label="Featured deals">
      <h2>
        Featured deals <Icon name="flame" size={20} />
      </h2>
      {d.tabs.length > 1 && (
        <TabBar label="Deal type" className="deal-tabs" items={d.tabs} value={d.deal} onChange={setDeal} />
      )}
      <ul>
        {d.rows.map((r) => {
          const x = r.data,
            p = unitPrice(r, picks.of(r.id)),
            q = cart.qty(r.id);
          return (
            <li key={r.id} data-id={r.id} className={q ? "in-cart" : ""}>
              <span className="d-ico">{x.icon ? <AdminIcon value={x.icon} className="s-ico" /> : (x.title || "?").slice(0, 1)}</span>
              <span className="d-t">
                <b>{x.title}</b>
                <small>{x.category || ""}</small>
              </span>
              <span className="d-p">{pmoney(p ?? 0, cur)}</span>
              {cart.off ? null : q ? (
                <span className="qty sm" role="group">
                  <button type="button" data-cart="dec" aria-label="Remove one" onClick={() => cart.act("dec", r.id)}>
                    −
                  </button>
                  <span>{q}</span>
                  <button type="button" data-cart="inc" aria-label="Add one" onClick={() => cart.act("inc", r.id)}>
                    +
                  </button>
                </span>
              ) : (
                <button type="button" className={btn("primary sm")} data-cart="add" aria-label={`Add ${x.title}`} onClick={() => cart.act("add", r.id)}>
                  Add
                </button>
              )}
            </li>
          );
        })}
      </ul>
    </aside>
  );
}

/** Services that start within 30 minutes (legacy render.quickStart). */
export function QuickStart({ svcs, cart, cur }: { svcs: ServiceRow[]; cart: CartOps; cur: Currency }) {
  const q = svcs.filter((r) => r.visible && isQuick(r) && num(r.data.price) !== null).slice(0, 4);
  if (!q.length) return null;
  return (
    <section className="quick" aria-label="Quick start">
      <h2>
        <Icon name="bolt" size={20} /> Quick start <small className="muted">starts within 30 minutes</small>
      </h2>
      <div className="quick-row">
        {q.map((r) => (
          <div key={r.id} className="q-card" data-id={r.id}>
            <b>{r.data.title}</b>
            <span className="muted">
              <Icon name="clock" size={13} /> {r.data.eta || "Fast start"}
            </span>
            <span className="q-p">{pmoney(num(r.data.price) ?? 0, cur)}</span>
            {cart.off ? null : (
              <button type="button" className={btn("primary sm")} data-cart="add" aria-label={`Add ${r.data.title}`} onClick={() => cart.act("add", r.id)}>
                Add
              </button>
            )}
          </div>
        ))}
      </div>
    </section>
  );
}

export function VersionSwitch({ st, ctx, g }: { st: St; ctx: ViewCtx; g: GameRow }) {
  const vs = groupOf(st, ctx, g);
  if (vs.length < 2) return null;
  return (
    <nav className="ver-switch" aria-label={`${g.data.group} versions`}>
      <span className="muted">{g.data.group}:</span>
      {vs.map((v) => (
        <Link key={v.id} href={routes.game(v.data.slug)} {...(v.id === g.id ? { "aria-current": "page" as const, className: "on" } : {})}>
          {v.data.name}
          {v.visible ? "" : " (hidden)"}
        </Link>
      ))}
    </nav>
  );
}

/** "You may also like": other versions of this game first, then popular games (legacy render.moreGames). */
export function MoreGames({ st, g, cur }: { st: St; g: GameRow; cur: Currency }) {
  const list = moreGames(st, g);
  if (!list.length) return null;
  return (
    <section className="more-games" aria-labelledby="more-h">
      <h2 id="more-h">You may also like</h2>
      <div className="game-grid four">
        {list.map((x) => (
          <GameCard key={x.id} st={st} r={x} ctx={{ admin: false }} cur={cur} />
        ))}
      </div>
    </section>
  );
}

/** Long text and FAQ for each game (legacy render.gameAbout). */
export function GameAbout({ d }: { d: GameRow["data"] }) {
  const faq = pairs(d.faq);
  if (!d.seo_text && !faq.length) return null;
  return (
    <section className="g-about">
      {d.seo_text ? (
        <div className="g-seo">
          <h2>About {d.name} boosting</h2>
          {String(d.seo_text)
            .split(/\n{2,}/)
            .map((p, i) => (
              <p key={i}>{p}</p>
            ))}
        </div>
      ) : null}
      {faq.length > 0 && (
        <div className="g-faq">
          <h2>{d.name} questions</h2>
          <Accordion items={faq.map((x) => [x.a, x.b])} />
        </div>
      )}
    </section>
  );
}

/** Sticky bar with item count, preview total, Clear and Review order (legacy render.renderCartBar). */
export function CartBar({ st, runs, g, cart, picks, onClear, onReview }: { st: St; runs: Run[]; g: GameRow; cart: Record<string, number>; picks: Record<string, unknown[]>; onClear: () => void; onReview: () => void }) {
  const lines = cartLines({ items: st.items, runs }, g, cart, picks);
  if (!lines.length) return <div id="cart-bar" className="cart-bar" hidden />;
  const sum = cartSum(lines);
  return (
    <div id="cart-bar" className="cart-bar">
      <div className="wrap cart-in">
        <div>
          <b>
            {sum.count} {sum.count === 1 ? "item" : "items"}
          </b>
          <span>{totalText(sum)}</span>
        </div>
        <div className="cart-act">
          <button type="button" className={btn("ghost sm")} data-cart="clear" onClick={onClear}>
            Clear
          </button>
          <button type="button" className={btn("primary")} data-act="order" onClick={onReview}>
            <Icon name="bag" size={18} /> Review order
          </button>
        </div>
      </div>
    </div>
  );
}
