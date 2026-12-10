"use client";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { Countdown } from "@/components/ui/Countdown";
import { Media } from "@/components/ui/Media";
import { RatingStars } from "@/components/ui/RatingStars";
import { toast } from "@/components/ui/Toast";
import { color } from "@/lib/color";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { num, pmoney, type Currency } from "@/features/pricing";
import { groupLeads, pairs, popularSort, servicesOf } from "@/features/catalog/lib/catalog";
import { StageArt } from "@/features/catalog/components/GameArt";
import { AdminButton } from "@/features/admin/slots";
import { HotFlame } from "@/components/brand/HotFlame";
import { features } from "@/lib/features";
import { bump } from "@/lib/motion";
import { useCart } from "@/features/cart/store";
import { parseOptions } from "@/features/pricing/lib/options";
import type { Catalog, GameRow, ServiceRow, SiteData } from "@/features/catalog/types";

const DEF_TICKS = ["Real players, never bots", "Live order tracking"];
const reduced = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;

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

/** Rotating game art behind the hero, or the admin's own picture/video (legacy heroStage + startHero). */
function HeroStage({ games, site }: { games: GameRow[]; site: SiteData }) {
  const [i, setI] = useState(0);
  const [tick, setTick] = useState(0); // restarts the timer after a dot is pressed
  const ref = useRef<HTMLDivElement>(null);
  const list = games.filter((g) => g.visible).slice(0, 6);
  useEffect(() => {
    if (list.length < 2 || reduced()) return;
    const t = setInterval(() => setI((n) => (n + 1) % list.length), 6500);
    return () => clearInterval(t);
  }, [list.length, tick]);
  useEffect(() => {
    let raf = 0;
    const move = (e: PointerEvent) => {
      if (raf) return;
      raf = requestAnimationFrame(() => {
        raf = 0;
        ref.current?.style.setProperty("--mx", ((e.clientX / innerWidth - 0.5) * 2).toFixed(3));
        ref.current?.style.setProperty("--my", ((e.clientY / innerHeight - 0.5) * 2).toFixed(3));
      });
    };
    document.addEventListener("pointermove", move, { passive: true });
    return () => document.removeEventListener("pointermove", move);
  }, []);
  if (site.hero_media && safeUrl(site.hero_media))
    return (
      <div className="hero-stage has-media" ref={ref}>
        <div className="hs-slides" aria-hidden="true">
          <div className="hs-slide on">
            <Media url={site.hero_media} className="hs-media" />
          </div>
        </div>
      </div>
    );
  if (!list.length) return null;
  const on = list[i % list.length] ?? list[0]!;
  return (
    <div className="hero-stage" aria-hidden="false" ref={ref}>
      <div className="hs-slides" aria-hidden="true">
        {list.map((g, k) => (
          <div
            key={g.id}
            className={k === i ? "hs-slide on" : "hs-slide"}
            style={{ ["--g" as string]: color(g.data.accent) }}
          >
            <StageArt d={g.data} />
          </div>
        ))}
      </div>
      <div className="hs-ui wrap">
        <Link className="hs-cap" href={routes.game(on.data.slug)} data-hs-cap>
          Now showing <b>{on.data.name}</b> <Icon name="arrow" size={16} />
        </Link>
        {list.length > 1 && (
          <div className="hs-dots" role="tablist" aria-label="Featured games">
            {list.map((g, k) => (
              <button
                key={g.id}
                type="button"
                role="tab"
                aria-selected={k === i}
                className={k === i ? "on" : ""}
                aria-label={g.data.name}
                onClick={() => {
                  setI(k);
                  setTick((t) => t + 1);
                }}
              />
            ))}
          </div>
        )}
      </div>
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

/** The first sentence of the headline stays white; the rest is the gold, slightly tilted "punch line". */
function Headline({ text }: { text: string }) {
  const m = text.match(/^(.+?[.!?])\s+(.+)$/);
  if (!m) return <h1>{text}</h1>;
  return (
    <h1>
      {m[1]}
      <br />
      <span className="h1-punch">{m[2]}</span>
    </h1>
  );
}

const NEEDS = [
  { key: "boost", icon: "⚔️", label: "Boosting" },
  { key: "coins", icon: "🪙", label: "Coins" },
  { key: "items", icon: "🎒", label: "Items" },
  { key: "accounts", icon: "👤", label: "Accounts" },
] as const;

/** The 3-tap picker: what you need → which game → which service, with the real price and Add to cart.
 *  Coins, items and accounts belong to the marketplace and stay "Soon" until it opens. */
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
      <fieldset className="p3-step">
        <legend>
          <b aria-hidden="true">1</b> What do you need?
        </legend>
        <div className="p3-needs">
          {NEEDS.map((n) =>
            n.key === "boost" ? (
              <button key={n.key} type="button" className="p3-need on" aria-pressed="true">
                <i aria-hidden="true">{n.icon}</i>
                {n.label}
              </button>
            ) : (
              <button
                key={n.key}
                type="button"
                className="p3-need"
                disabled={!features.marketplace}
                aria-pressed="false"
              >
                <i aria-hidden="true">{n.icon}</i>
                {n.label}
                {!features.marketplace ? <small>Soon</small> : null}
              </button>
            ),
          )}
        </div>
      </fieldset>
      <label className="p3-step">
        <span className="p3-lg">
          <b aria-hidden="true">2</b> Which game?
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
            <b aria-hidden="true">3</b> Which service?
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

const CATS = [
  { icon: "⚔️", label: "Boosting", live: true, tone: "b" },
  { icon: "🎓", label: "Coaching", live: false, tone: "b" },
  { icon: "🪙", label: "Coins", live: false, tone: "m" },
  { icon: "🎒", label: "Items", live: false, tone: "m" },
  { icon: "👤", label: "Accounts", live: false, tone: "m" },
  { icon: "⚡", label: "Top up", live: false, tone: "m" },
  { icon: "🎁", label: "Gift cards", live: false, tone: "m" },
  { icon: "✨", label: "Skins", live: false, tone: "m" },
] as const;

/** "What are you after?": the kinds of things the shop sells. Only boosting is live today; the rest say Soon. */
function Categories() {
  return (
    <div className="was-sec">
      <h2 className="was-h">What are you after?</h2>
      <ul className="was">
        {CATS.map((c) => (
          <li key={c.label} className={`wa wa-${c.tone}${c.live ? " live" : ""}`}>
            {c.live ? (
              <Link href={routes.section("games")}>
                <span className="wa-ic" aria-hidden="true">
                  {c.icon}
                </span>
                <b>{c.label}</b>
                <small>Live!</small>
              </Link>
            ) : (
              <span aria-disabled="true">
                <span className="wa-ic" aria-hidden="true">
                  {c.icon}
                </span>
                <b>{c.label}</b>
                <small>Soon</small>
              </span>
            )}
          </li>
        ))}
      </ul>
    </div>
  );
}

/** Headline, rating, ticks, buttons and the 3-tap picker, then "Popular right now" and "What are you after?"
 *  (legacy homeHero, redesign stage 2). */
export function Hero({
  st,
  s,
  games,
  cur,
  discord,
}: {
  st: Pick<Catalog, "items">;
  s: SiteData;
  games: GameRow[];
  cur: Currency;
  discord: string;
}) {
  const vis = games.filter((g) => g.visible),
    ticks = ((s.trust_ticks || []).length ? (s.trust_ticks as string[]) : DEF_TICKS).filter(
      (t) => !RETIRED_TICK.test(t),
    );
  const hot = hotOf(st, games, 5);
  const pick = popularSort(st, groupLeads(st, { admin: false }, vis));
  return (
    <section className="hero hero-v2">
      <HeroStage games={games} site={s} />
      <div className="wrap hero-grid">
        <div className="hero-copy">
          {s.status ? (
            <span className="pill">
              <i />
              {s.status}
            </span>
          ) : null}
          <Headline text={s.headline || ""} />
          <p className="lead">{s.subheadline}</p>
          {s.rating ? (
            <p className="rate">
              <RatingStars value={5} label={false} />
              <b>{s.rating}</b> overall score
              {s.rating_count ? (
                <>
                  {" · "}
                  <span>{s.rating_count} reviews</span>
                </>
              ) : null}
            </p>
          ) : null}
          {ticks.length ? (
            <ul className="ticks">
              {ticks.slice(0, 3).map((t, i) => (
                <li key={i}>
                  <Icon name="check" size={16} />
                  {t}
                </li>
              ))}
            </ul>
          ) : null}
          <div className="cta">
            {discord ? (
              <a className={btn("ghost")} href={discord} target="_blank" rel="noopener">
                <Icon name="chat" /> Join our Discord
              </a>
            ) : null}
            <Link className={btn("ghost")} href={routes.section("games")}>
              All games
            </Link>
          </div>
          <AdminButton action="edit-site">✎ Edit site settings</AdminButton>{" "}
          <AdminButton action="home-sections">☰ Arrange homepage</AdminButton>
        </div>
        {pick.length > 0 && <Picker st={st} games={pick} cur={cur} />}
      </div>
      <div className="wrap">
        {hot.length > 0 && (
          <div className="pop-row" aria-labelledby="pop-h">
            <h2 id="pop-h">Popular right now</h2>
            <ul className="pops">
              {hot.slice(0, 5).map(({ g, r }, i) => (
                <li key={r.id}>
                  <Link className="popc" href={routes.game(g.data.slug)}>
                    {i === 0 ? <HotFlame size={52} className="popc-hot" /> : null}
                    <b>{r.data.title}</b>
                    <small>{g.data.name}</small>
                    <span className="popc-p">{pmoney(num(r.data.price) ?? 0, cur)}</span>
                  </Link>
                </li>
              ))}
            </ul>
          </div>
        )}
        <Categories />
      </div>
    </section>
  );
}

export { hotOf };
