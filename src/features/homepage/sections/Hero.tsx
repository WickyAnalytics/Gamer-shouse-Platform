"use client";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { Countdown } from "@/components/ui/Countdown";
import { toast } from "@/components/ui/Toast";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { num, pmoney, type Currency } from "@/features/pricing";
import { pairs, servicesOf } from "@/features/catalog/lib/catalog";
import { AdminButton } from "@/features/admin/slots";
import { HotFlame } from "@/components/brand/HotFlame";
import { features } from "@/lib/features";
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

const reducedMotion = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;

/** The house between the two modes: its eyes follow the mouse, it makes a :O face while the mouse is over Boosting or
 *  Marketplace, and a click rolls it to the left wall, it bounces and rolls back. Decoration only: the two mode cards
 *  are the real links, so the house is a plain button with a playful label. Reduced motion: no tracking, no roll. */
function useHouse() {
  const ref = useRef<HTMLButtonElement>(null);
  const [wow, setWow] = useState(false);
  const [rolling, setRolling] = useState(false);
  useEffect(() => {
    if (reducedMotion()) return;
    let raf = 0;
    const move = (e: PointerEvent) => {
      if (raf) return;
      raf = requestAnimationFrame(() => {
        raf = 0;
        const el = ref.current;
        if (!el) return;
        const r = el.getBoundingClientRect();
        const dx = e.clientX - (r.left + r.width / 2),
          dy = e.clientY - (r.top + r.height / 2),
          d = Math.hypot(dx, dy) || 1,
          k = Math.min(1, d / 220);
        // pupils move up to 3 drawing units inside the eye whites
        el.style.setProperty("--px", ((dx / d) * 3 * k).toFixed(2));
        el.style.setProperty("--py", ((dy / d) * 3 * k).toFixed(2));
      });
    };
    document.addEventListener("pointermove", move, { passive: true });
    return () => {
      document.removeEventListener("pointermove", move);
      cancelAnimationFrame(raf);
    };
  }, []);
  const roll = () => {
    const el = ref.current;
    if (!el || rolling || reducedMotion()) return;
    const box = el.parentElement?.getBoundingClientRect(),
      r = el.getBoundingClientRect();
    if (!box) return;
    const rtl = getComputedStyle(el).direction === "rtl";
    // distance from the house to the Boosting side's outer wall, and how far it turns to cover it
    const dist = Math.max(0, (rtl ? box.right - r.right : r.left - box.left) - 10);
    const turns = (dist / (Math.PI * r.width)) * 360;
    el.style.setProperty("--rx", `${rtl ? dist : -dist}px`);
    el.style.setProperty("--rr", `${rtl ? turns : -turns}deg`);
    setRolling(true);
  };
  const side = { onPointerEnter: () => setWow(true), onPointerLeave: () => setWow(false), onFocus: () => setWow(true), onBlur: () => setWow(false) };
  return { ref, wow, rolling, roll, done: () => setRolling(false), side };
}

/** The simple home hero: the admin's headline, then "Select your mode": Boosting on the left (Player 1), the
 *  Marketplace on the right (Player 2, "Coming soon" while it is closed), the playful house in the middle. */
export function Hero({ s, mark }: { s: SiteData; mark?: React.ReactNode }) {
  const ticks = ((s.trust_ticks || []).length ? (s.trust_ticks as string[]) : DEF_TICKS).filter((t) => !RETIRED_TICK.test(t));
  const { ref: houseRef, wow, rolling, roll, done, side } = useHouse();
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
          <Link className="ah-mode-side is-p1" href={routes.boosting()} {...side}>
            <span className="ah-px is-p1">P1</span>
            <h2>Boosting</h2>
            <p>Real players level, rank and farm for you. Pay first, then track every step.</p>
            <span className="ah-btn is-cta">
              Start boosting <Icon name="arrow" size={16} />
            </span>
          </Link>
          <button
            ref={houseRef}
            type="button"
            className={`ah-mode-house hh-house${wow ? " is-wow" : ""}${rolling ? " is-rolling" : ""}`}
            aria-label="Roll the house"
            onClick={roll}
            onAnimationEnd={(e) => {
              if (e.animationName === "hh-roll") done();
            }}
          >
            {mark}
          </button>
          <Link
            className={features.marketplace ? "ah-mode-side is-p2" : "ah-mode-side is-p2 is-closed"}
            href={routes.marketplace()}
            {...side}
          >
            <span className="ah-px is-p2">P2</span>
            <h2>Marketplace</h2>
            <p>Coins, items, accounts and top-ups from sellers, on one marketplace.</p>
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
      </div>
    </section>
  );
}

/** "Popular right now": the hot services, shown on the All games page under the Boosting mode. */
export function PopularNow({ st, games, cur }: { st: Pick<Catalog, "items">; games: GameRow[]; cur: Currency }) {
  const hot = hotOf(st, games, 2).slice(0, 4);
  if (!hot.length) return null;
  return (
    <section className="hh-pop" aria-labelledby="pop-h">
      <div className="wrap">
        <div className="ah-sec-head">
          <h2 id="pop-h" className="ah-h2">
            Popular right now
          </h2>
        </div>
        <ul className="hh-pops">
          {hot.map(({ g, r }, i) => (
            <li key={r.id}>
              <Link className={i === 0 ? "ah-cab is-hot hh-popc" : "ah-cab is-p1 hh-popc"} href={routes.service(r.id)}>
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
    </section>
  );
}

export { hotOf };
