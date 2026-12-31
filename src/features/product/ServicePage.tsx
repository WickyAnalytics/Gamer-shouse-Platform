"use client";
import Link from "next/link";
import { useState } from "react";
import { Accordion } from "@/components/ui/Accordion";
import { askForPrice } from "@/features/chat/widget/state";
import { Badge } from "@/components/ui/Badge";
import { btn } from "@/components/ui/Button";
import { cardClass, priceClass } from "@/components/ui/Card";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon, Media } from "@/components/ui/Media";
import { RatingStars } from "@/components/ui/RatingStars";
import { toast } from "@/components/ui/Toast";
import { cn } from "@/lib/cn";
import { color } from "@/lib/color";
import { bump, reduced } from "@/lib/motion";
import { routes } from "@/lib/routes";
import { safeUrl } from "@/lib/url";
import { useUi } from "@/lib/ui-store";
import { useCanBuy } from "@/features/auth/use-me";
import { num, parseOptions, pickedIdx, pmoney, unitPrice } from "@/features/pricing";
import { useCurrency } from "@/features/cart/currency";
import { useCart, usePicks } from "@/features/cart/store";
import { pairs, rowsOf, servicesOf } from "@/features/catalog/lib/catalog";
import { GameRail } from "@/features/catalog/components/GameRail";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton } from "@/features/admin/slots";
import { RunsBox } from "@/features/runs/RunsBox";
import { runOpen } from "@/features/runs/lib/runs";
import { NotFoundBlock } from "@/components/layout/NotFoundBlock";
import type { GameRow, ReviewRow, ServiceRow } from "@/features/catalog/types";
import { BuildBox } from "./BuildBox";

const paras = (t: unknown) =>
  String(t || "")
    .split(/\n\s*\n/)
    .map((p) => p.trim())
    .filter(Boolean);
const reviewFor = (rv: ReviewRow, r: ServiceRow) => {
  const t = String(rv.data.service || "")
    .trim()
    .toLowerCase();
  return !!t && (t === String(r.id) || t === String(r.data.title || "").trim().toLowerCase());
};

/** A service's own page with the "Build your order" box (legacy product.renderService + app.paintBuild). */
export function ServicePage({ seed, id }: { seed: PageSeed; id: string }) {
  const { v, ctx } = useView(seed);
  const st = v.catalog,
    s = st.site.data;
  const cur = useCurrency(s);
  const [qty, setQty] = useState(1);
  const [gal, setGal] = useState(0);
  const picksAll = usePicks((x) => x.picks);
  const setPick = usePicks((x) => x.setPick);
  const disc = useUi((u) => u.disc);
  const openCheckout = useUi((u) => u.openCheckout);
  const buys = useCanBuy();
  // hidden services, or services of a hidden game or category, only for admins (legacy app.curService)
  const r0 = st.items.find((x): x is ServiceRow => x.kind === "service" && x.id === id);
  const g = r0 && st.items.find((x): x is GameRow => x.kind === "game" && x.data.slug === r0.data.game);
  const r = r0 && g && (ctx.admin || (r0.visible && g.visible && servicesOf(st, g.data.slug).includes(r0))) ? r0 : undefined;
  if (!r || !g) return <NotFoundBlock title="Service not found" text="This service doesn’t exist or isn’t public yet." />;

  const d = r.data,
    pk = picksAll[r.id],
    gs = parseOptions(d.options),
    sel = pickedIdx(gs, pk),
    unit = unitPrice(r, pk);
  const gallery = ((d.gallery as string[] | undefined) || []).map(safeUrl).filter(Boolean);
  const reviews = rowsOf(st, "review").filter((x) => x.visible && reviewFor(x, r));
  const avg = reviews.length ? reviews.reduce((t, x) => t + (+(x.data.rating ?? 5) || 5), 0) / reviews.length : 0;
  const related = servicesOf(st, g.data.slug)
    .filter((x) => x.id !== r.id)
    .sort((a, b) => +(b.data.category === d.category) - +(a.data.category === d.category) || (b.data.hot ? 1 : 0) - (a.data.hot ? 1 : 0))
    .slice(0, 4);
  const steps = pairs(s.steps),
    myRuns = v.runs.filter((x) => x.service_id === r.id && runOpen(x));
  const faq = pairs(d.faq as string[] | undefined);
  const reqs = (d.requirements as string[] | undefined) || [];
  const addToCart = () => {
    const c = useCart.getState().cart[g.data.slug]?.[r.id] ?? 0,
      n = Math.min(99, c + qty);
    useCart.getState().setQty(g.data.slug, r.id, n);
    bump(".hdr-cart");
    return n;
  };
  const total = unit !== null ? pmoney(+(unit * qty).toFixed(2), cur) : "Quote";
  return (
    <>
      <GameRail st={st} ctx={ctx} />
      <div className="svc-page" style={{ ["--acc" as string]: color(g.data.accent) }}>
        <div className="wrap">
          <nav className="crumbs" aria-label="Breadcrumb">
            <Link href={routes.game(g.data.slug)}>
              <Icon name="back" size={14} /> {g.data.name}
            </Link>
            <span aria-hidden="true">›</span>
            <span>{d.category || "Services"}</span>
          </nav>
          <div className="sp-grid">
            <div className="sp-main">
              {gallery.length ? (
                <div className="sp-gal">
                  <div className="sp-hero" id="sp-hero">
                    <Media url={gallery[gal] ?? gallery[0]} className="sp-media" alt={d.title} />
                  </div>
                  {gallery.length > 1 && (
                    <div className="sp-thumbs" role="group" aria-label="Pictures">
                      {gallery.map((u, i) => (
                        <button key={i} type="button" data-gal={i} aria-label={`Show picture ${i + 1}`} aria-pressed={i === gal} onClick={() => setGal(i)}>
                          <Media url={u} />
                        </button>
                      ))}
                    </div>
                  )}
                </div>
              ) : null}
              <p className="sp-game">
                <span className="ah-px is-p1">{g.data.name}</span>
                {d.category ? <span className="ah-px">{d.category}</span> : null}
              </p>
              <h1>
                {d.icon && !gallery.length ? <AdminIcon value={d.icon} className="sp-ico" /> : null}
                {d.title} {d.badge ? <Badge tone="hot">{d.badge}</Badge> : null}
              </h1>
              <p className="sp-meta">
                {reviews.length ? (
                  <>
                    <RatingStars value={avg} /> <b>{avg.toFixed(1)}</b> · {reviews.length} review{reviews.length === 1 ? "" : "s"}
                  </>
                ) : null}
                {d.eta ? (
                  <>
                    {" "}
                    <span>
                      <Icon name="clock" size={14} /> Starts in {d.eta}
                    </span>
                  </>
                ) : null}
              </p>
              {d.summary ? <p className="lead">{d.summary}</p> : null}
              {d.description ? (
                <section className="sp-sec">
                  {paras(d.description).map((p, i) => (
                    <p key={i}>
                      {p.split("\n").map((ln, k) => (
                        <span key={k}>
                          {k ? <br /> : null}
                          {ln}
                        </span>
                      ))}
                    </p>
                  ))}
                </section>
              ) : null}
              {(d.includes || []).length ? (
                <section className="sp-sec">
                  <h2>What you get</h2>
                  <ul className="ticks">
                    {(d.includes || []).map((x, i) => (
                      <li key={i}>
                        <Icon name="check" size={16} /> {x}
                      </li>
                    ))}
                  </ul>
                </section>
              ) : null}
              {reqs.length || d.notes ? (
                <section className="sp-sec">
                  <h2>Requirements</h2>
                  {reqs.length ? (
                    <ul className="reqs">
                      {reqs.map((x, i) => (
                        <li key={i}>{x}</li>
                      ))}
                    </ul>
                  ) : null}
                  {d.notes ? <p className="muted">{d.notes}</p> : null}
                </section>
              ) : null}
              {myRuns.length ? (
                <section className="sp-sec">
                  <h2>Next runs for this service</h2>
                  <div className="runs-box">
                    <RunsBox st={st} runs={v.runs} site={s} o={{ service: r.id }} cur={cur} />
                  </div>
                </section>
              ) : null}
              {steps.length ? (
                <section className="sp-sec">
                  <h2>How it works</h2>
                  <ol className="sp-steps">
                    {steps.map((x, i) => (
                      <li key={i}>
                        <b>{x.a}</b>
                        {x.b ? <span>{x.b}</span> : null}
                      </li>
                    ))}
                  </ol>
                </section>
              ) : null}
              {d.eta ? (
                <section className="sp-sec">
                  <h2>How long it takes</h2>
                  <p>
                    <Icon name="clock" size={16} /> We usually start within <b>{d.eta}</b>. Your booster confirms the exact time with you on Discord.
                  </p>
                </section>
              ) : null}
              {faq.length ? (
                <section className="sp-sec">
                  <h2>Questions</h2>
                  <Accordion items={faq.map((x) => [x.a, x.b])} />
                </section>
              ) : null}
              {reviews.length ? (
                <section className="sp-sec">
                  <h2>Reviews</h2>
                  <div className="sp-revs">
                    {reviews.slice(0, 6).map((x) => (
                      <figure key={x.id} className={cardClass}>
                        <blockquote>{x.data.text}</blockquote>
                        <figcaption>
                          <RatingStars value={x.data.rating || 5} /> {x.data.author}
                        </figcaption>
                      </figure>
                    ))}
                  </div>
                </section>
              ) : null}
              {related.length ? (
                <section className="sp-sec">
                  <h2>Related services</h2>
                  <div className="sp-rel">
                    {related.map((x) => {
                      const p = num(x.data.price);
                      return (
                        <Link key={x.id} className={cn(cardClass, "sp-relc")} href={routes.service(x.id)}>
                          <b>{x.data.title}</b>
                          <span className="muted">{x.data.category || ""}</span>
                          <span className={priceClass}>{p !== null ? `from ${pmoney(p, cur)}` : "Quote"}</span>
                        </Link>
                      );
                    })}
                  </div>
                </section>
              ) : null}
              {ctx.admin ? (
                <p className="adm adm-tools static" data-id={r.id}>
                  <AdminButton action="edit-service" arg={r.id} className="">
                    ✎ Edit this service
                  </AdminButton>
                </p>
              ) : null}
            </div>
            <aside className="build" data-id={r.id} aria-labelledby="bb-h">
              <BuildBox
                s={s}
                gs={gs}
                sel={sel}
                unit={unit}
                qty={qty}
                setQty={setQty}
                disc={disc}
                cur={cur}
                onPick={(gi, val) => setPick(r.id, gi, val)}
                buys={buys}
                onAdd={() => toast(`Added to your cart (${addToCart()} in cart)`)}
                onBuy={() => {
                  addToCart();
                  openCheckout(g.data.slug, 1);
                }}
                onAsk={() => askForPrice(d.title || "this service", g.data.name)}
              />
            </aside>
          </div>
        </div>
        <div className="bb-mini" aria-hidden="true">
          <span>
            <b data-bb-total>{total}</b>
          </span>
          <span className="bb-mini-b">
            {gs.length ? (
              <button
                type="button"
                className={btn("ghost sm")}
                data-bb-jump
                tabIndex={-1}
                onClick={() => {
                  const b = document.querySelector<HTMLElement>(".build");
                  b?.scrollIntoView({ behavior: reduced() ? "auto" : "smooth", block: "start" });
                  b?.querySelector<HTMLElement>("input, select, button")?.focus({ preventScroll: true });
                }}
              >
                Options
              </button>
            ) : null}
            {buys ? (<button
              type="button"
              className={btn("primary sm")}
              data-act="svc-buy"
              tabIndex={-1}
              onClick={() => {
                addToCart();
                openCheckout(g.data.slug, 1);
              }}
            >
              Buy now
            </button>) : null}
          </span>
        </div>
      </div>
    </>
  );
}
