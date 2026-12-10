"use client";
import { HotFlame } from "@/components/brand/HotFlame";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { Icon, type IconName } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { chipClass } from "@/components/ui/Chip";
import { AutoBadge } from "@/components/ui/Badge";
import { useUi } from "@/lib/ui-store";
import { color } from "@/lib/color";
import { routes } from "@/lib/routes";
import { num, pmoney, type Currency } from "@/features/pricing";
import { groupLeads, groupOf, pairs, popularSort } from "@/features/catalog/lib/catalog";
import { GameCard } from "@/features/catalog/components/GameCard";
import { SectionHead } from "@/features/catalog/components/SectionHead";
import { AdminButton } from "@/features/admin/slots";
import type { Catalog, GameRow, SiteData, ViewCtx } from "@/features/catalog/types";
import { hotOf } from "./Hero";

type St = Pick<Catalog, "items">;
const reduced = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;

/** Numbers strip; each number counts up once when it scrolls into view (legacy countUp). */
function CountUp({ raw }: { raw: string }) {
  const el = useRef<HTMLElement>(null);
  useEffect(() => {
    const node = el.current;
    const m = raw.match(/^(\D*)([\d,]+(?:\.\d+)?)(.*)$/);
    if (!node || !m || reduced() || !("IntersectionObserver" in window)) return;
    const [, pre = "", digits = "", post = ""] = m;
    const to = parseFloat(digits.replace(/,/g, "")),
      dec = (digits.split(".")[1] || "").length,
      comma = digits.includes(",");
    const fmt = (n: number) => {
      let x = n.toFixed(dec);
      if (comma) x = Number(x).toLocaleString("en-US", { minimumFractionDigits: dec, maximumFractionDigits: dec });
      return pre + x + post;
    };
    let raf = 0;
    const io = new IntersectionObserver(
      (ents) =>
        ents.forEach((en) => {
          if (!en.isIntersecting) return;
          io.disconnect();
          const t0 = performance.now();
          const step = (t: number) => {
            const k = Math.min(1, (t - t0) / 1100);
            node.textContent = fmt(to * (1 - Math.pow(1 - k, 3)));
            if (k < 1) raf = requestAnimationFrame(step);
            else node.textContent = raw;
          };
          raf = requestAnimationFrame(step);
        }),
      { threshold: 0.4 },
    );
    io.observe(node);
    return () => {
      io.disconnect();
      cancelAnimationFrame(raf);
    };
  }, [raw]);
  return (
    <b ref={el} data-count={raw}>
      {raw}
    </b>
  );
}
export function Stats({ s }: { s: SiteData }) {
  const stats = pairs(s.stats);
  if (!stats.length) return null;
  return (
    <section className="strip">
      <div className="wrap stats">
        {stats.map((x, i) => (
          <div key={i}>
            <CountUp raw={x.a} />
            <span>{x.b}</span>
          </div>
        ))}
      </div>
    </section>
  );
}

export function Popular({ st, games, cur }: { st: St; games: GameRow[]; cur: Currency }) {
  const box = useRef<HTMLDivElement>(null);
  const list = popularSort(st, groupLeads(st, { admin: false }, games.filter((g) => g.visible))).slice(0, 10);
  if (list.length < 2) return null;
  const scroll = (dir: number) => box.current?.scrollBy({ left: dir * box.current.clientWidth * 0.8, behavior: reduced() ? "auto" : "smooth" });
  return (
    <section id="popular" className="pop">
      <div className="wrap">
        <SectionHead title="Popular games" sub="What our customers order most.">
          <span className="car-btns">
            <button type="button" className={chipClass()} data-car="-1" aria-label="Scroll left" onClick={() => scroll(-1)}>
              <Icon name="back" size={16} />
            </button>
            <button type="button" className={chipClass()} data-car="1" aria-label="Scroll right" onClick={() => scroll(1)}>
              <Icon name="arrow" size={16} />
            </button>
          </span>
        </SectionHead>
        <div className="carousel" tabIndex={0} aria-label="Popular games, scroll sideways" ref={box}>
          {list.map((r) => (
            <GameCard key={r.id} st={st} r={r} ctx={{ admin: false }} cur={cur} />
          ))}
        </div>
      </div>
    </section>
  );
}

export function Hot({ st, games, cur }: { st: St; games: GameRow[]; cur: Currency }) {
  const hot = hotOf(st, games);
  if (!hot.length) return null;
  return (
    <section id="hot" className="hot-sec">
      <div className="wrap">
        <SectionHead title="Hot services" sub="Popular picks across all games." />
        <div className="hot-grid">
          {hot.slice(0, 8).map(({ g, r }) => (
            <Link key={r.id} className="hot-card" href={`${routes.game(g.data.slug)}?q=${encodeURIComponent(r.data.title ?? "")}`} style={{ ["--g" as string]: color(g.data.accent) }}>
              <span className="hc-top">
                {r.data.badge ? <AutoBadge text={r.data.badge} /> : <HotFlame size={44} />}
                <small>{g.data.name}</small>
              </span>
              <b>{r.data.title}</b>
              {r.data.summary ? <span className="hc-sum">{r.data.summary}</span> : null}
              <span className="hc-p">
                from <strong>{pmoney(num(r.data.price) ?? 0, cur)}</strong>
                {r.data.eta ? (
                  <>
                    {" · "}
                    <Icon name="clock" size={13} /> {r.data.eta}
                  </>
                ) : null}
              </span>
            </Link>
          ))}
        </div>
      </div>
    </section>
  );
}

/** The games ticker: every game as a small logo chip, scrolling slowly (legacy renderMarquee). */
export function Ticker({ games }: { games: GameRow[] }) {
  const list = games.filter((g) => g.visible);
  if (list.length < 2) return null;
  const reps = Math.max(1, Math.ceil(8 / list.length));
  const row = Array.from({ length: reps }).flatMap((_, k) =>
    list.map((g) => (
      <Link key={`${k}-${g.id}`} className="mq-chip" href={routes.game(g.data.slug)} style={{ ["--g" as string]: color(g.data.accent) }} tabIndex={-1}>
        {g.data.icon ? <AdminIcon value={g.data.icon} className="mq-ico" /> : <span className="mq-ini">{(g.data.name || "?").slice(0, 2)}</span>}
        <b>{g.data.name}</b>
      </Link>
    )),
  );
  return (
    <section className="marquee" aria-label="Games we boost">
      <div className="mq-track" aria-hidden="true">
        <div className="mq-row">{row}</div>
        <div className="mq-row">{row}</div>
      </div>
    </section>
  );
}

export function Values({ s }: { s: SiteData }) {
  const vals = pairs(s.values);
  if (!vals.length) return null;
  const ics: IconName[] = ["tag", "bolt", "shield"];
  return (
    <section className="values">
      <div className="wrap">
        <h2 className="v-title">Optimize your time with {s.brand || "us"}</h2>
        <div className="v-grid">
          {vals.slice(0, 3).map((x, i) => (
            <article key={i} className="v-card">
              <span className="ring">
                <Icon name={ics[i] ?? "check"} size={34} />
              </span>
              <h3>{x.a}</h3>
              <p>{x.b}</p>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}

export function Games({ st, ctx, games, s, cur, discord }: { st: St; ctx: ViewCtx; games: GameRow[]; s: SiteData; cur: Currency; discord: string }) {
  const [q, setQ] = useState("");
  const v = q.trim().toLowerCase();
  const leads = groupLeads(st, ctx, games);
  return (
    <section id="games">
      <div className="wrap">
        <SectionHead title="Pick your game" sub="Every game has its own price list.">
          <AdminButton action="add" arg="game">
            + Add game
          </AdminButton>
        </SectionHead>
        <label className="search game-search">
          <Icon name="search" size={18} />
          <input id="game-q" type="search" placeholder="Search games" aria-label="Search games" autoComplete="off" value={q} onChange={(e) => setQ(e.target.value)} />
        </label>
        <div className="game-grid" id="game-grid">
          {leads.map((r, i, a) => {
            // same text the old data-name held: name, group and the names of the other versions
            const vers = ctx.admin ? [] : groupOf(st, ctx, r).filter((x) => x.visible);
            const names = `${r.data.name || ""} ${r.data.group || ""} ${vers.map((x) => x.data.name).join(" ")}`.toLowerCase();
            return <GameCard key={r.id} st={st} r={r} ctx={ctx} first={i === 0} last={i === a.length - 1} cur={cur} hidden={!!v && !names.includes(v)} />;
          })}
          {s.more_games ? (
            <div className="game more">
              <div>
                <h3>More games soon</h3>
                <p>{s.more_games}</p>
                {discord ? (
                  <a className={btn("link")} href={discord} target="_blank" rel="noopener">
                    Ask on Discord
                  </a>
                ) : null}
              </div>
            </div>
          ) : null}
        </div>
      </div>
    </section>
  );
}

const DEF_STEPS = [
  { a: "Pick your services", b: "Browse the price list and add what you need." },
  { a: "Send your order", b: "Add your server, character and notes." },
  { a: "Confirm with your team", b: "We agree the ETA and details with you on Discord." },
  { a: "We play, you progress", b: "Track every step until the job is done." },
];
export function How({ s }: { s: SiteData }) {
  const steps0 = pairs(s.steps),
    steps = steps0.length ? steps0 : DEF_STEPS,
    feats = pairs(s.features);
  const ics: IconName[] = ["search", "chat", "check", "bolt"];
  return (
    <section id="how" className="alt how">
      <div className="wrap">
        <SectionHead title="How it works" sub="From your first click to a finished job." />
        <ol className="steps-v">
          {steps.map((x, i) => (
            <li key={i} style={{ ["--i" as string]: i }}>
              <span className="sv-ic">
                <Icon name={ics[i] ?? "check"} size={26} />
              </span>
              <span className="sv-n">{i + 1}</span>
              <h3>{x.a}</h3>
              <p>{x.b}</p>
            </li>
          ))}
        </ol>
        {feats.length > 0 && (
          <>
            <h3 className="why-h">Why choose us</h3>
            <div className="feats">
              {feats.map((x, i) => (
                <div key={i}>
                  <h3>{x.a}</h3>
                  <p>{x.b}</p>
                </div>
              ))}
            </div>
          </>
        )}
      </div>
    </section>
  );
}

const DEF_PROTECT = [
  { a: "Refund before work starts", b: "Changed your mind before a booster starts? You get your money back." },
  { a: "Fair refund if a job is not finished", b: "If we can't finish, you pay only for the part that is done." },
  { a: "Account safety and privacy", b: "Login details are only seen by your booster and are removed when the job is done." },
];
export function Protection({ s, guaranteePage }: { s: SiteData; guaranteePage: boolean }) {
  const items = pairs(s.protection).length ? pairs(s.protection) : DEF_PROTECT;
  return (
    <section id="protection" className="protect">
      <div className="wrap">
        <div className="pr-card">
          <div className="pr-l">
            <span className="ring">
              <Icon name="shield" size={34} />
            </span>
            <h2>{s.protection_title || "House Guarantee"}</h2>
            <p className="muted">{s.protection_text || "Every order is covered. If something goes wrong, we make it right."}</p>
            {guaranteePage && (
              <Link className={btn("ghost sm")} href={routes.page("guarantee")}>
                Read the House Guarantee
              </Link>
            )}
          </div>
          <ul className="pr-list">
            {items.map((x, i) => (
              <li key={i}>
                <Icon name="check" size={18} />
                <div>
                  <b>{x.a}</b>
                  <p>{x.b}</p>
                </div>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  );
}

export function Rewards({ s, signed, cur }: { s: SiteData; signed: boolean; cur: Currency }) {
  const openLogin = useUi((u) => u.openLogin);
  const rw = pairs(s.rewards)
    .map((x) => ({ at: parseFloat(x.a), text: x.b }))
    .filter((x) => isFinite(x.at));
  if (!rw.length) return null;
  return (
    <section id="rewards">
      <div className="wrap">
        <SectionHead title="VIP rewards" sub="Spend more, unlock more. Paid orders count toward your total." />
        <ol className="ladder">
          {rw.map((x, i) => (
            <li key={i} style={{ ["--i" as string]: i }}>
              <span className="tier">Tier {i + 1}</span>
              <b>{pmoney(x.at, cur)}</b>
              <span>{x.text}</span>
            </li>
          ))}
        </ol>
        <p className="muted">
          {signed ? (
            <Link href={routes.account()}>See your progress</Link>
          ) : (
            <>
              <button type="button" className={btn("link")} onClick={() => void openLogin("up")}>
                Create a free account
              </button>{" "}
              to track your spend and unlock rewards.
            </>
          )}
        </p>
      </div>
    </section>
  );
}
