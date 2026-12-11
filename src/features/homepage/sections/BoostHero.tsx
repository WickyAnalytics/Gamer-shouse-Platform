"use client";
import Link from "next/link";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { routes } from "@/lib/routes";
import { color } from "@/lib/color";
import { num, pmoney, type Currency } from "@/features/pricing";
import { groupLeads, popularSort, servicesOf } from "@/features/catalog/lib/catalog";
import { StageArt } from "@/features/catalog/components/GameArt";
import type { Catalog, GameRow, ServiceRow, SiteData } from "@/features/catalog/types";

const DEF_TICKS = ["Real players, never bots", "Pay first, then track every step"];
const RETIRED_TICK = /pay(ment)?\s+after/i;

/** Boosting hero: the most popular game's art behind the title, and a "Popular offers" panel with tabs by category,
 *  built only from real services with a fixed price (no made-up offers, ratings or counters). */
export function BoostHero({
  st,
  s,
  games,
  cur,
}: {
  st: Pick<Catalog, "items">;
  s: SiteData;
  games: GameRow[];
  cur: Currency;
}) {
  const leads = popularSort(
    st,
    groupLeads(
      st,
      { admin: false },
      games.filter((g) => g.visible),
    ),
  );
  const top = leads.find((g) => servicesOf(st, g.data.slug).length) ?? leads[0];
  // every priced service of the popular games, hot ones first, grouped by category
  const all: Array<{ g: GameRow; r: ServiceRow }> = [];
  for (const g of leads)
    for (const r of servicesOf(st, g.data.slug)) if (num(r.data.price) !== null) all.push({ g, r });
  all.sort((a, b) => +!!b.r.data.hot - +!!a.r.data.hot);
  const cats: string[] = [];
  for (const x of all) {
    const c = x.r.data.category || "Other";
    if (!cats.includes(c)) cats.push(c);
    if (cats.length === 5) break;
  }
  const [tab, setTab] = useState("");
  const cur0 = cats.includes(tab) ? tab : (cats[0] ?? "");
  const offers = all.filter((x) => (x.r.data.category || "Other") === cur0).slice(0, 3);
  const ticks = ((s.trust_ticks || []).length ? (s.trust_ticks as string[]) : DEF_TICKS).filter(
    (t) => !RETIRED_TICK.test(t),
  );
  return (
    <section className="bh ah-screen" style={top ? { ["--acc" as string]: color(top.data.accent) } : undefined}>
      {top ? (
        <div className="bh-art" aria-hidden="true">
          <StageArt d={top.data} />
        </div>
      ) : null}
      <div className="wrap bh-grid">
        <div className="bh-copy">
          <span className="ah-px is-p1">P1 · Boosting</span>
          <h1 className="ah-display">
            <span className="ah-stripes">Boosting</span>
          </h1>
          <p className="ah-lead">
            Too busy to grind? Real players level, rank and farm for you. You pay first, then follow every step of the
            job.
          </p>
          <div className="hub-cta">
            <Link className={btn("primary big")} href={routes.games()}>
              Pick your game <Icon name="arrow" size={18} />
            </Link>
            <Link className={btn("ghost")} href={routes.track()}>
              Track an order
            </Link>
          </div>
          {ticks.length ? (
            <ul className="ticks bh-ticks">
              {ticks.slice(0, 3).map((t, i) => (
                <li key={i}>
                  <Icon name="check" size={16} />
                  {t}
                </li>
              ))}
            </ul>
          ) : null}
        </div>
        {cats.length ? (
          <div className="ah-panel bh-offers">
            <h2 className="ah-h3">Popular offers</h2>
            <div className="ah-tabs is-p1 bh-tabs" role="tablist" aria-label="Offer type">
              {cats.map((c) => (
                <button
                  key={c}
                  type="button"
                  role="tab"
                  className="ah-tab"
                  aria-selected={c === cur0}
                  onClick={() => setTab(c)}
                >
                  {c}
                </button>
              ))}
            </div>
            <div role="tabpanel" aria-label={cur0}>
              <ul className="bh-list">
                {offers.map(({ g, r }) => (
                  <li key={r.id}>
                    <Link
                      className={r.data.hot ? "ah-cab is-hot bh-card" : "ah-cab is-p1 bh-card"}
                      href={routes.service(r.id)}
                    >
                      <small className="ah-caps">{g.data.name}</small>
                      <b>{r.data.title}</b>
                      {r.data.eta ? (
                        <small className="bh-eta">
                          <Icon name="clock" size={13} /> Starts in {r.data.eta}
                        </small>
                      ) : null}
                      <span className="ah-price">
                        <small>from</small>
                        {pmoney(num(r.data.price) ?? 0, cur)}
                      </span>
                    </Link>
                  </li>
                ))}
              </ul>
            </div>
          </div>
        ) : null}
      </div>
    </section>
  );
}

/** "How it works" for boosting, in the same three-step look as the Marketplace page. */
export function BoostSteps() {
  const STEPS = [
    { a: "Pick your boost", b: "Choose your game and the service you need. Prices are fixed by the house." },
    { a: "Pay first", b: "Checkout like any order. Work only starts after payment." },
    { a: "We play, you track", b: "A hired booster does the job and you follow every step live." },
  ];
  return (
    <section aria-labelledby="bh-how" className="bh-how">
      <div className="wrap">
        <div className="ah-sec-head">
          <h2 id="bh-how" className="ah-h2">
            How it works
          </h2>
        </div>
        <ol className="mk-steps">
          {STEPS.map((x, i) => (
            <li key={x.a} className="ah-panel">
              <span className="ah-diamond">
                <b>{i + 1}</b>
              </span>
              <h3 className="ah-h3">{x.a}</h3>
              <p className="ah-body">{x.b}</p>
            </li>
          ))}
        </ol>
      </div>
    </section>
  );
}
