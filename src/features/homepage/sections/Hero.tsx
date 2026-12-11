"use client";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { Countdown } from "@/components/ui/Countdown";
import { toast } from "@/components/ui/Toast";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { num, pmoney, type Currency } from "@/features/pricing";
import { groupLeads, pairs, popularSort, servicesOf } from "@/features/catalog/lib/catalog";
import { AdminButton } from "@/features/admin/slots";
import { HotFlame } from "@/components/brand/HotFlame";
import { features } from "@/lib/features";
import { bump } from "@/lib/motion";
import { useCart } from "@/features/cart/store";
import { parseOptions } from "@/features/pricing/lib/options";
import type { Catalog, GameRow, ServiceRow, SiteData } from "@/features/catalog/types";

const DEF_TICKS = ["Real players, never bots", "Live order tracking"];

/** Promo bar with copyable codes and a countdown (legacy homePromo). */
export function Promo({ s }: { s: SiteData }) {
  const codes = pairs(s.promo_codes);
  if (!s.promo && !codes.length) return null;
  const link = safeUrl(s.promo_link);
  const copy = (code: string) =>
    (navigator.clipboard?.writeText(code) ?? Promise.reject()).then(
      () => toast(`Code ${code} copied`),
      () => toast(`Your code: ${code}`),
    );
  return (
    <div className="promo">
      {s.promo ? (
        link ? (
          <a href={link} target="_blank" rel="noopener">
            {s.promo}
          </a>
        ) : (
          s.promo
        )
      ) : null}
      {codes.map((c) => (
        <button
          key={c.a}
          type="button"
          className="promo-code"
          data-copy={c.a}
          aria-label={`Copy code ${c.a}${c.b ? ", " + c.b : ""}`}
          onClick={() => void copy(c.a)}
        >
          <b>{c.a}</b>
          {c.b ? <span>{c.b}</span> : null}
          <Icon name="copy" size={14} />
        </button>
      ))}
      {s.promo_ends ? <Countdown until={s.promo_ends} label="Ends in" /> : null}
    </div>
  );
}

const hotOf = (st: Pick<Catalog, "items">, games: GameRow[], per = Infinity) => {
  const hot: Array<{ g: GameRow; r: ServiceRow }> = [];
  games
    .filter((g) => g.visible)
    .forEach((g) =>
      servicesOf(st, g.data.slug)
        .filter((r) => r.data.hot && num(r.data.price) !== null)
        .slice(0, per)
        .forEach((r) => hot.push({ g, r })),
    );
  return hot;
};

/** Ticks the site may no longer promise: payment now comes before the work (george, 10 Dec 2026). */
const RETIRED_TICK = /pay(ment)?\s+after/i;

/** Quick order: which game → which service, with the real price and Add to cart (or Choose options). */
function Picker({ st, games, cur }: { st: Pick<Catalog, "items">; games: GameRow[]; cur: Currency }) {
  const [game, setGame] = useState("");
  const [svc, setSvc] = useState("");
  const g = games.find((x) => x.data.slug === game) ?? games[0];
  const svcs = g ? servicesOf(st, g.data.slug).filter((r) => num(r.data.price) !== null) : [];
  const r = svcs.find((x) => x.id === svc) ?? svcs[0];
  if (!g) return null;
  const price = r ? num(r.data.price) : null;
  const hasOptions = !!r && parseOptions(r.data.options).length > 0;
  return (
    <form
      className="pick3"
      aria-label="Quick order"
      onSubmit={(e) => {
        e.preventDefault();
        if (!r) return;
        useCart.getState().add(g.data.slug, r.id);
        bump(".hdr-cart");
        toast(`${r.data.title} added to your cart`);
      }}
    >
      <p className="p3-title">
        <span className="ah-px is-p1">Quick order</span>
      </p>
      <label className="p3-step">
        <span className="p3-lg">
          <b aria-hidden="true">1</b> Which game?
        </span>
        <select
          value={g.data.slug}
          onChange={(e) => {
            setGame(e.target.value);
            setSvc("");
          }}
        >
          {games.map((x) => (
            <option key={x.id} value={x.data.slug}>
              {x.data.name}
            </option>
          ))}
        </select>
      </label>
      {svcs.length ? (
        <label className="p3-step">
          <span className="p3-lg">
            <b aria-hidden="true">2</b> Which service?
          </span>
          <select value={r?.id} onChange={(e) => setSvc(e.target.value)}>
            {svcs.map((x) => (
              <option key={x.id} value={x.id}>
                {x.data.title}
              </option>
            ))}
          </select>
        </label>
      ) : null}
      <div className="p3-foot">
        <div>
          {price !== null ? (
            <span className="p3-price">
              {hasOptions ? <small>from </small> : null}
              {pmoney(price, cur)}
            </span>
          ) : null}
          {r?.data.eta ? (
            <small className="p3-eta">
              <Icon name="clock" size={13} /> {r.data.eta}
            </small>
          ) : null}
        </div>
        {r && hasOptions ? (
          <Link className={btn("primary")} href={routes.service(r.id)}>
            Choose options <Icon name="arrow" size={16} />
          </Link>
        ) : r ? (
          <button className={btn("primary")} type="submit">
            Add to cart <Icon name="arrow" size={16} />
          </button>
        ) : (
          <Link className={btn("primary")} href={routes.game(g.data.slug)}>
            Show prices <Icon name="arrow" size={16} />
          </Link>
        )}
      </div>
      <Link className="p3-all" href={routes.game(g.data.slug)}>
        See every {g.data.name} price
      </Link>
    </form>
  );
}

/** The simple home hero (redesign Stage 3): the admin's headline, then "Select your mode": Boosting on the left
 *  (Player 1), the Marketplace on the right (Player 2, "Coming soon" while it is closed), the house in the middle.
 *  Under it a quick order bar and four popular services. Everything else lives on the Boosting and All games pages. */
export function Hero({
  st,
  s,
  games,
  cur,
  mark,
}: {
  st: Pick<Catalog, "items">;
  s: SiteData;
  games: GameRow[];
  cur: Currency;
  mark?: React.ReactNode;
}) {
  const vis = games.filter((g) => g.visible),
    ticks = ((s.trust_ticks || []).length ? (s.trust_ticks as string[]) : DEF_TICKS).filter(
      (t) => !RETIRED_TICK.test(t),
    );
  const hot = hotOf(st, games, 2).slice(0, 4);
  const pick = popularSort(st, groupLeads(st, { admin: false }, vis));
  return (
    <section className="home-hero ah-screen" aria-labelledby="home-h">
      <div className="wrap">
        <div className="hh-copy">
          {s.status ? (
            <span className="pill">
              <i />
              {s.status}
            </span>
          ) : null}
          <h1 id="home-h">{s.headline || "Gamers House"}</h1>
          {s.subheadline ? <p className="ah-lead">{s.subheadline}</p> : null}
          <AdminButton action="edit-site">✎ Edit site settings</AdminButton>{" "}
          <AdminButton action="home-sections">☰ Arrange homepage</AdminButton>
        </div>

        <p className="hh-select">
          <span className="ah-stripes">Select your mode</span>
        </p>
        <div className="ah-mode hh-mode">
          <Link className="ah-mode-side is-p1" href={routes.boosting()}>
            <span className="ah-px is-p1">P1</span>
            <h2>Boosting</h2>
            <p>Real players level, rank and farm for you. Pay first, then track every step.</p>
            <span className="ah-btn is-cta">
              Start boosting <Icon name="arrow" size={16} />
            </span>
          </Link>
          <span className="ah-mode-house" aria-hidden="true">
            {mark}
          </span>
          <Link
            className={features.marketplace ? "ah-mode-side is-p2" : "ah-mode-side is-p2 is-closed"}
            href={routes.marketplace()}
          >
            <span className="ah-px is-p2">P2</span>
            <h2>Marketplace</h2>
            <p>Coins, items and accounts, sold and delivered by the house.</p>
            {features.marketplace ? (
              <span className="ah-btn is-p2">
                Open the market <Icon name="arrow" size={16} />
              </span>
            ) : (
              <span className="ah-btn is-soon">Coming soon</span>
            )}
          </Link>
        </div>

        {ticks.length ? (
          <ul className="ticks hh-ticks">
            {ticks.slice(0, 3).map((t, i) => (
              <li key={i}>
                <Icon name="check" size={16} />
                {t}
              </li>
            ))}
          </ul>
        ) : null}

        {pick.length > 0 && <Picker st={st} games={pick} cur={cur} />}

        {hot.length > 0 && (
          <div className="hh-pop" aria-labelledby="pop-h">
            <div className="ah-sec-head">
              <h2 id="pop-h" className="ah-h2">
                Popular right now
              </h2>
              <Link className={btn("ghost sm")} href={routes.games()}>
                All games <Icon name="arrow" size={14} />
              </Link>
            </div>
            <ul className="hh-pops">
              {hot.map(({ g, r }, i) => (
                <li key={r.id}>
                  <Link
                    className={i === 0 ? "ah-cab is-hot hh-popc" : "ah-cab is-p1 hh-popc"}
                    href={routes.service(r.id)}
                  >
                    {i === 0 ? <HotFlame size={44} className="popc-hot" /> : null}
                    <small className="ah-caps">{g.data.name}</small>
                    <b>{r.data.title}</b>
                    <span className="ah-cab-foot">
                      <span className="ah-price">
                        <small>from</small>
                        {pmoney(num(r.data.price) ?? 0, cur)}
                      </span>
                      <Icon name="arrow" size={18} />
                    </span>
                  </Link>
                </li>
              ))}
            </ul>
          </div>
        )}
      </div>
    </section>
  );
}

export { hotOf };
