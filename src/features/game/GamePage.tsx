"use client";
import Link from "next/link";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { color } from "@/lib/color";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { bump } from "@/lib/motion";
import { readRaw, writeRaw } from "@/lib/storage";
import { useClientValue } from "@/lib/use-client";
import { useUi } from "@/lib/ui-store";
import { useCurrency } from "@/features/cart/currency";
import { useCart, usePicks } from "@/features/cart/store";
import { categoryList, categoryNames, modesOf, runTypes, servicesOf, SORTS, type ListView } from "@/features/catalog/lib/catalog";
import { GameRail } from "@/features/catalog/components/GameRail";
import { StageArt } from "@/features/catalog/components/GameArt";
import { HiddenBadge } from "@/features/catalog/components/SectionHead";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton } from "@/features/admin/slots";
import { RunsBox } from "@/features/runs/RunsBox";
import { useAuth, can } from "@/features/auth/store";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { NotFoundBlock } from "@/components/layout/NotFoundBlock";
import { ServiceList, type CartOps, type PickOps } from "./ServiceList";
import { CartBar, Deals, GameAbout, MoreGames, QuickStart, VersionSwitch } from "./GameParts";

const qParam = () => new URLSearchParams(location.search).get("q") ?? "";
const layoutPref = () => (readRaw("gh_layout") === "list" ? "list" : "grid");

/** A game's price list (legacy render.renderGame + app.paintList). */
export function GamePage({ seed, slug }: { seed: PageSeed; slug: string }) {
  const { v, ctx } = useView(seed);
  const a = useAuth();
  const st = v.catalog,
    g = st.items.find((r) => r.kind === "game" && r.data.slug === slug && (r.visible || ctx.admin));
  const cur = useCurrency(st.site.data);
  const urlQ = useClientValue(qParam, "");
  const savedLayout = useClientValue(layoutPref, "grid");
  const [view, setView] = useState<ListView & { deal: string; layout: string | null; q0: boolean }>({ cat: "", q: "", tag: "", sort: "pop", mode: "", deal: "pop", layout: null, q0: false });
  const q = view.q0 ? view.q : urlQ;
  const layout = view.layout ?? savedLayout;
  const cartAll = useCart((s) => s.cart);
  const { add, setQty, clearGame } = useCart.getState();
  const picksAll = usePicks((s) => s.picks);
  const setPick = usePicks((s) => s.setPick);
  const openCheckout = useUi((u) => u.openCheckout);
  const buys = useCanBuy();
  if (!g || g.kind !== "game")
    return <NotFoundBlock title="Game not found" text="This game doesn’t exist or isn’t public yet." back="See all games" />;

  const d = g.data,
    gc = cartAll[d.slug] ?? {};
  const svcs = servicesOf(st, d.slug, ctx.admin),
    cats = categoryList(st, d.slug, ctx.admin);
  const names = categoryNames(st, d.slug, ctx.admin).filter((n) => ctx.admin || servicesOf(st, d.slug).some((s) => (s.data.category || "Other") === n));
  const cat = names.includes(view.cat) ? view.cat : "";
  const types = runTypes(d, svcs),
    tag = types.includes(view.tag) ? view.tag : "";
  const modes = (["selfplay", "piloted"] as const).filter((m) => svcs.some((r) => modesOf(r).includes(m)));
  const runsAdmin = ctx.signed && st.source === "db" && (ctx.catalog || !!a.access.team_leader || ["owner", "admin"].includes(a.role ?? "") || can(a, "catalog"));
  const hasRuns = v.runs.some((x) => x.game === d.slug) || runsAdmin;

  const cart: CartOps = {
    off: !buys,
    qty: (id) => (buys ? (gc[id] ?? 0) : 0),
    act: (kind, id) => {
      if (kind === "add") add(d.slug, id);
      else if (kind === "inc") setQty(d.slug, id, Math.min(99, (gc[id] ?? 0) + 1));
      else setQty(d.slug, id, (gc[id] ?? 0) - 1);
      if (kind !== "dec") {
        bump(".hdr-cart");
        bump(`.svc[data-id="${CSS.escape(id)}"], .q-card[data-id="${CSS.escape(id)}"]`);
      }
      // keep keyboard focus on the same card after it re-renders
      const after = kind === "dec" && (gc[id] ?? 0) <= 1 ? "add" : kind === "add" ? "inc" : kind;
      requestAnimationFrame(() => document.querySelector<HTMLElement>(`#svc-list .svc[data-id="${CSS.escape(id)}"] [data-cart="${after}"]`)?.focus({ preventScroll: true }));
    },
  };
  const picks: PickOps = { of: (id) => picksAll[id], set: (id, gi, val) => setPick(id, gi, val) };
  const set = (p: Partial<typeof view>) => setView((x) => ({ ...x, ...p }));
  const discord = safeUrl(st.site.data.discord);
  const s = st.site.data;

  return (
    <>
      <GameRail st={st} ctx={ctx} cur={d.slug} />
      <div className="game-page" style={{ ["--acc" as string]: color(d.accent) }}>
        <header className="g-head">
          <div className="g-bg" aria-hidden="true">
            <StageArt d={d} />
          </div>
          <div className="wrap">
            <Link className="back" href={routes.games()}>
              <Icon name="back" size={16} /> All games
            </Link>
            <div className="g-title">
              <div>
                <span className={d.status === "Coming soon" ? "st soon" : "st live"}>{d.status || "Live"}</span>
                <h1>
                  <AdminIcon value={d.icon} className="h-ico" />
                  {d.name} boosting services <HiddenBadge row={g} />
                </h1>
                {d.description ? <p className="lead">{d.description}</p> : null}
                {s.rating ? (
                  <p className="trust">
                    <span className="stars" aria-hidden="true">
                      ★★★★★
                    </span>{" "}
                    <b>{s.rating}</b> overall score{s.rating_count ? ` · ${s.rating_count} reviews` : ""}
                  </p>
                ) : null}
              </div>
              {ctx.admin ? (
                <div className="g-adm">
                  <AdminButton action="edit-game" arg={g.id}>
                    ✎ Edit game
                  </AdminButton>
                  <AdminButton action="add-category" arg={d.slug}>
                    + Add category
                  </AdminButton>
                  <AdminButton action="add" arg="service">
                    + Add service
                  </AdminButton>
                  <AdminButton action="import-prices" arg={d.slug}>
                    Import prices
                  </AdminButton>
                  {ctx.catalog ? (
                    <AdminButton action="grid" arg={d.slug}>
                      Bulk edit
                    </AdminButton>
                  ) : null}
                  <AdminButton action="hide-game" arg={g.id}>
                    {g.visible ? "Hide game" : "Show game"}
                  </AdminButton>
                  <AdminButton action="del-game" arg={g.id} className="adm adm-add danger">
                    Delete game
                  </AdminButton>
                </div>
              ) : null}
            </div>
            <VersionSwitch st={st} ctx={ctx} g={g} />
            {d.notice ? <p className="notice">{d.notice}</p> : null}
            {d.contact ? (
              <p className="muted contact-line">
                Direct contact for {d.name}: <b>{d.contact}</b>
              </p>
            ) : null}
          </div>
        </header>
        <div className="wrap">
          {buys ? null : <CantBuy />}
          {svcs.length ? <QuickStart svcs={svcs} cart={cart} cur={cur} /> : null}
          {hasRuns ? (
            <div className="runs-box">
              <RunsBox st={st} runs={v.runs} site={s} o={{ game: d.slug, admin: runsAdmin }} cur={cur} />
            </div>
          ) : null}
          {svcs.length || (ctx.admin && cats.length) ? (
            <>
              <div className="toolbar">
                <div id="svc-cats" className="cat-tabs" role="tablist">
                  {["", ...names].map((c) => {
                    const row = cats.find((x) => x.data.name === c);
                    return (
                      <button key={c} type="button" role="tab" aria-selected={cat === c} className={cat === c ? "on" : ""} data-cat={c} onClick={() => set({ cat: c })}>
                        {c && row?.data.badge ? <em className="bdg">{row.data.badge}</em> : null}
                        {c && row?.data.icon ? <AdminIcon value={row.data.icon} className="tab-ico" /> : null}
                        <span>{c || "All"}</span>
                      </button>
                    );
                  })}
                </div>
                {types.length > 0 && (
                  <div id="svc-tags" className="tag-chips" role="group" aria-label="Run type">
                    {["", ...types].map((t) => (
                      <button key={t} type="button" aria-pressed={tag === t} className={tag === t ? "on" : ""} data-tag={t} onClick={() => set({ tag: t })}>
                        {t || "All run types"}
                      </button>
                    ))}
                  </div>
                )}
                <div className="tb-row">
                  <div id="svc-modes" className="tag-chips" role="group" aria-label="Play mode" hidden={!modes.length}>
                    {modes.length
                      ? ([["", "All modes"], ...modes.map((m) => [m, m === "selfplay" ? "Selfplay" : "Piloted"])] as Array<[string, string]>).map(([k, l]) => (
                          <button key={k} type="button" aria-pressed={view.mode === k} className={view.mode === k ? "on" : ""} data-mode={k} onClick={() => set({ mode: k })}>
                            {l}
                          </button>
                        ))
                      : null}
                  </div>
                  <label className="tb-sort">
                    Sort{" "}
                    <select id="svc-sort" value={view.sort} onChange={(e) => set({ sort: e.target.value })}>
                      {SORTS.map(([k, l]) => (
                        <option key={k} value={k}>
                          {l}
                        </option>
                      ))}
                    </select>
                  </label>
                  <div className="tb-view" role="group" aria-label="Layout">
                    {(
                      [
                        ["grid", "▦", "Show as cards"],
                        ["list", "☰", "Show as a list"],
                      ] as const
                    ).map(([k, icon, label]) => (
                      <button
                        key={k}
                        type="button"
                        data-layout={k}
                        aria-pressed={layout === k}
                        aria-label={label}
                        onClick={() => {
                          writeRaw("gh_layout", k);
                          set({ layout: k });
                        }}
                      >
                        {icon}
                      </button>
                    ))}
                  </div>
                </div>
                <label className="search">
                  <Icon name="search" size={18} />
                  <input id="svc-q" type="search" placeholder={`Search ${d.name} services`} aria-label="Search services" value={q} onChange={(e) => set({ q: e.target.value, q0: true })} />
                </label>
              </div>
              <div className="g-layout">
                <div id="deals">
                  <Deals st={st} g={g} deal={view.deal} setDeal={(x) => set({ deal: x })} cart={cart} picks={picks} cur={cur} />
                </div>
                <div id="svc-list" className={layout === "list" ? "as-list" : undefined}>
                  <ServiceList st={st} ctx={ctx} g={g} view={{ cat, q, tag, sort: view.sort, mode: modes.includes(view.mode as "selfplay") ? view.mode : "" }} cart={cart} picks={picks} cur={cur} />
                </div>
              </div>
              <MoreGames st={st} g={g} cur={cur} />
              <GameAbout d={d} />
            </>
          ) : (
            <div className="empty">
              <h3>{d.status === "Coming soon" ? "Prices are coming soon" : "No services yet"}</h3>
              <p>{ctx.admin ? "Use “+ Add category”, “+ Add service” or “Import prices” above to build this list." : "Ask us on Discord and we’ll quote your order."}</p>
              {discord && !ctx.admin ? (
                <a className={btn("primary")} href={discord} target="_blank" rel="noopener">
                  <Icon name="chat" /> Join our Discord
                </a>
              ) : null}
            </div>
          )}
        </div>
        <CartBar st={st} runs={v.runs} g={g} cart={buys ? gc : {}} picks={picksAll} onClear={() => clearGame(d.slug)} onReview={() => openCheckout(d.slug)} />
      </div>
    </>
  );
}
