"use client";
import { askForPrice } from "@/features/chat/widget/state";
import { HotFlame } from "@/components/brand/HotFlame";
import Link from "next/link";
import { btn } from "@/components/ui/Button";
import { Badge } from "@/components/ui/Badge";
import { EmptyState } from "@/components/ui/EmptyState";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { routes } from "@/lib/routes";
import { parseOptions, pickedIdx, unitPrice, type Currency } from "@/features/pricing";
import { categoryList, isQuick, matchService, servicesOf, sortServices, SORTS, type ListView } from "@/features/catalog/lib/catalog";
import { HiddenBadge } from "@/features/catalog/components/SectionHead";
import { AdminButton, ItemTools } from "@/features/admin/slots";
import type { Catalog, GameRow, ServiceRow, ViewCtx } from "@/features/catalog/types";
import { OptionControl } from "./OptionControl";
import { PriceTag } from "./PriceTag";

/** off = this account can't buy: no cart buttons */
export type CartOps = { off?: boolean; qty: (id: string) => number; act: (kind: "add" | "inc" | "dec", id: string) => void };
export type PickOps = { of: (id: string) => unknown[] | undefined; set: (id: string, gi: number, v: unknown) => void };

/** The price list, by category or as one sorted list (legacy render.renderLedger). */
export function ServiceList({ st, ctx, g, view, cart, picks, cur }: { st: Pick<Catalog, "items">; ctx: ViewCtx; g: GameRow; view: ListView; cart: CartOps; picks: PickOps; cur: Currency }) {
  const slug = g.data.slug,
    all = servicesOf(st, slug, ctx.admin),
    cats = categoryList(st, slug, ctx.admin),
    filtered = !!(view.cat || view.q || view.tag || view.mode);
  const match = (r: ServiceRow) => matchService(r, view);
  const row = (r: ServiceRow, first: boolean, last: boolean, canMove: boolean) => (
    <ServiceCard key={r.id} r={r} first={first} last={last} canMove={canMove} cart={cart} picks={picks} cur={cur} />
  );
  if (view.sort && view.sort !== "pop") {
    const rows = sortServices(
      all.filter((r) => (!view.cat || (r.data.category || "Other") === view.cat) && match(r)),
      view.sort,
    );
    return rows.length ? (
      <section className="cat">
        <div className="cat-h">
          <h2>{SORTS.find((x) => x[0] === view.sort)?.[1]}</h2>
        </div>
        <div className="svc-grid">{rows.map((r) => row(r, true, true, false))}</div>
      </section>
    ) : (
      <EmptyState title="Nothing matches" text="Try another filter, or ask us for a custom quote." />
    );
  }
  const out = cats
    .filter((c) => !view.cat || c.data.name === view.cat)
    .map((c, ci) => {
      const name = c.data.name,
        rows = all.filter((r) => (r.data.category || "Other") === name && match(r));
      if (!rows.length && (!ctx.admin || filtered)) return null;
      const canMove = !filtered,
        real = !!c.id && !c.derived;
      return (
        <section key={name} className="cat">
          <div className="cat-h">
            <h2>
              <AdminIcon value={c.data.icon} className="c-ico" />
              {name}
            </h2>
            <HiddenBadge row={c} />
            {ctx.admin && real ? (
              <span className="adm adm-tools-inline" data-id={c.id} data-cat={name}>
                {canMove ? (
                  <>
                    <AdminButton action="cat-up" arg={c.id} className="" disabled={ci === 0}>
                      ↑
                    </AdminButton>
                    <AdminButton action="cat-down" arg={c.id} className="" disabled={ci === cats.length - 1}>
                      ↓
                    </AdminButton>
                  </>
                ) : null}
                <AdminButton action="add-in-cat" arg={name} className="">
                  + Service
                </AdminButton>
                <ItemTools row={c} canReorder={false} className="contents" editLabel="Rename" />
              </span>
            ) : null}
          </div>
          {c.data.description ? <p className="muted cat-d">{c.data.description}</p> : null}
          {rows.length ? (
            <div className="svc-grid">{rows.map((r, i) => row(r, i === 0, i === rows.length - 1, canMove))}</div>
          ) : (
            <p className="muted empty-cat">No services in this category yet.</p>
          )}
        </section>
      );
    })
    .filter(Boolean);
  return out.length ? (
    <>{out}</>
  ) : (
    <EmptyState
      title="Nothing matches"
      text={view.q ? `No service matches “${view.q}”. Try another word or ask us on Discord.` : "Try another filter, or ask us for a custom quote."}
    />
  );
}

/** One service card (legacy render.svcRow). Redesign Stage 4: a cabinet card; the picture strip only shows when the
 *  admin set an icon (the two-letter placeholder made the game page a wall on phones). The price is a preview; the database prices the order again. */
export function ServiceCard({ r, first, last, canMove, cart, picks, cur }: { r: ServiceRow; first: boolean; last: boolean; canMove: boolean; cart: CartOps; picks: PickOps; cur: Currency }) {
  const d = r.data,
    pk = picks.of(r.id),
    p = unitPrice(r, pk),
    gs = parseOptions(d.options),
    sel = pickedIdx(gs, pk),
    qty = cart.qty(r.id);
  return (
    <article className={["svc", d.hot ? "hot" : "", r.visible ? "" : "is-hidden", qty ? "in-cart" : ""].filter(Boolean).join(" ")} data-id={r.id}>
      {d.icon ? (
        <div className="s-art" aria-hidden="true">
          <AdminIcon value={d.icon} className="s-ico big" />
        </div>
      ) : null}
      {d.hot ? (
        <em className="bdg-flame">
          <HotFlame size={48} label="Hot, popular pick" />
        </em>
      ) : null}
      <div className="s-body">
        <h3 className="name">
          <Link className="s-link" href={routes.service(r.id)}>
            {d.title}
          </Link>{" "}
          <HiddenBadge row={r} />
        </h3>
        {d.badge ? (
          <p className="s-badge">
            <Badge tone="hot">{d.badge}</Badge>
          </p>
        ) : null}
        {d.summary ? <p className="s-sum">{d.summary}</p> : null}
        {(d.tags || []).length ? (
          <p className="s-tags">
            {(d.tags || []).slice(0, 4).map((t, i) => (
              <span key={i}>{t}</span>
            ))}
          </p>
        ) : null}
        {(d.includes || []).length ? (
          <ul className="inc">
            {(d.includes || []).slice(0, 4).map((x, i) => (
              <li key={i}>{x}</li>
            ))}
          </ul>
        ) : null}
        {gs.length ? (
          <div className="opts">
            {gs.map((o, gi) => (
              <OptionControl key={gi} o={o} gi={gi} v={sel[gi]} onPick={(i, v) => picks.set(r.id, i, v)} />
            ))}
          </div>
        ) : null}
        {d.notes ? <p className="notes">{d.notes}</p> : null}
        {d.eta ? (
          <p className="eta">
            <Icon name="clock" size={14} /> Starts in {d.eta}
            {isQuick(r) ? (
              <>
                {" "}
                <Badge tone="new">Quick start</Badge>
              </>
            ) : null}
          </p>
        ) : null}
      </div>
      <div className="s-buy">
        <div className="l-p">
          {p !== null ? (
            <>
              <PriceTag p={p} cur={cur} />
              {d.unit ? <small>{d.unit}</small> : null}
            </>
          ) : (
            <b className="q">Quote</b>
          )}
        </div>
        {cart.off ? null : qty ? (
          <div className="qty" role="group" aria-label="Quantity">
            <button type="button" data-cart="dec" aria-label="Remove one" onClick={() => cart.act("dec", r.id)}>
              −
            </button>
            <span>{qty}</span>
            <button type="button" data-cart="inc" aria-label="Add one" onClick={() => cart.act("inc", r.id)}>
              +
            </button>
          </div>
        ) : p !== null ? (
          <button type="button" className={btn("primary sm")} data-cart="add" onClick={() => cart.act("add", r.id)}>
            Add to order
          </button>
        ) : (
          // no fixed price: no $0 orders (21_no_zero_orders.sql), staff quote it in the chat
          <button type="button" className={btn("ghost sm")} data-act="ask-price" onClick={() => askForPrice(d.title || "this service", d.game)}>
            Ask for a price
          </button>
        )}
      </div>
      <ItemTools row={r} first={first} last={last} canReorder={canMove} />
    </article>
  );
}
