"use client";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { useRouter } from "next/navigation";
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
import type { Catalog, GameRow, ServiceRow, SiteData } from "@/features/catalog/types";

const DEF_TICKS = ["Real players, never bots", "Live order tracking", "Pay after we agree the details"];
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
        <button key={c.a} type="button" className="promo-code" data-copy={c.a} aria-label={`Copy code ${c.a}${c.b ? ", " + c.b : ""}`} onClick={() => void copy(c.a)}>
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
          <div key={g.id} className={k === i ? "hs-slide on" : "hs-slide"} style={{ ["--g" as string]: color(g.data.accent) }}>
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

/** Headline, game picker, rating, ticks and the "Popular right now" list (legacy homeHero). */
export function Hero({ st, s, games, cur, discord }: { st: Pick<Catalog, "items">; s: SiteData; games: GameRow[]; cur: Currency; discord: string }) {
  const router = useRouter();
  const vis = games.filter((g) => g.visible),
    ticks = (s.trust_ticks || []).length ? (s.trust_ticks as string[]) : DEF_TICKS;
  const hot = hotOf(st, games, 5);
  const pick = popularSort(st, groupLeads(st, { admin: false }, vis));
  const [sel, setSel] = useState("");
  return (
    <section className="hero">
      <HeroStage games={games} site={s} />
      <div className="wrap hero-grid">
        <div>
          {s.status ? (
            <span className="pill">
              <i />
              {s.status}
            </span>
          ) : null}
          <h1>{s.headline}</h1>
          <p className="lead">{s.subheadline}</p>
          {vis.length > 0 && (
            <form
              className="hero-pick"
              data-hero-pick
              onSubmit={(e) => {
                e.preventDefault();
                const v = sel || pick[0]?.data.slug;
                if (v) router.push(routes.game(v));
              }}
            >
              <label htmlFor="hero-game" className="sr">
                Choose your game
              </label>
              <select id="hero-game" value={sel || pick[0]?.data.slug} onChange={(e) => setSel(e.target.value)}>
                {pick.map((g) => (
                  <option key={g.id} value={g.data.slug}>
                    {g.data.name}
                  </option>
                ))}
              </select>
              <button className={btn("primary")} type="submit">
                Show prices <Icon name="arrow" size={16} />
              </button>
            </form>
          )}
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
          <ul className="ticks">
            {ticks.slice(0, 3).map((t, i) => (
              <li key={i}>
                <Icon name="check" size={16} />
                {t}
              </li>
            ))}
          </ul>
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
          <AdminButton action="edit-site">✎ Edit site settings</AdminButton> <AdminButton action="home-sections">☰ Arrange homepage</AdminButton>
        </div>
        {hot.length > 0 && (
          <aside className="ledger-mini glass" aria-label="Popular services">
            <h2>
              Popular right now <Icon name="flame" size={20} />
            </h2>
            <ul className="ledger">
              {hot.slice(0, 5).map(({ g, r }) => (
                <li key={r.id}>
                  <Link href={routes.game(g.data.slug)}>
                    <span className="l-t">
                      {r.data.title}
                      <small>{g.data.name}</small>
                    </span>
                    <span className="l-d" />
                    <b className="l-p">{pmoney(num(r.data.price) ?? 0, cur)}</b>
                  </Link>
                </li>
              ))}
            </ul>
          </aside>
        )}
      </div>
    </section>
  );
}

export { hotOf };
