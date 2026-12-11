"use client";
import Link from "next/link";
import { useState } from "react";
import { routes } from "@/lib/routes";
import { color } from "@/lib/color";
import { safeUrl } from "@/lib/url";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { features } from "@/lib/features";
import { StageArt } from "@/features/catalog/components/GameArt";
import type { GameRow } from "@/features/catalog/types";

type GameData = GameRow["data"];
const KINDS = [
  { key: "accounts", icon: "👤", label: "Accounts" },
  { key: "coins", icon: "🪙", label: "Coins" },
  { key: "items", icon: "🎒", label: "Items" },
  { key: "topups", icon: "🎁", label: "Top-ups & gift cards" },
] as const;
const REGIONS = ["US", "EU", "KR", "Asia", "SAM"];
const STEPS = [
  { a: "Sellers list offers", b: "Sellers put up their own offers and prices. The house runs the games and categories." },
  { a: "You pay first", b: "Checkout like any order on Gamers House." },
  { a: "Delivered and confirmed", b: "The seller delivers, you confirm it arrived, and you can track it all the way." },
];

/** Marketplace (Player 2), laid out like a real market: categories, games, filters, offers. It is closed until real
 *  sellers and offers exist (features.marketplace), so the offer list says so plainly: no fake listings or prices. */
export function MarketplacePage({ games, discord }: { games: GameData[]; discord?: string }) {
  const [kind, setKind] = useState<(typeof KINDS)[number]["key"]>("accounts");
  const [game, setGame] = useState(games[0]?.slug ?? "");
  const g = games.find((x) => x.slug === game);
  const k = KINDS.find((x) => x.key === kind)!;
  const dc = safeUrl(discord);
  const open = features.marketplace;
  return (
    <div className="mk">
      <section className="hub-head ah-screen is-p2 mk-head">
        <div className="wrap">
          <nav className="crumbs" aria-label="Breadcrumb">
            <Link href={routes.home()}>Home</Link>
            <span aria-hidden="true">›</span>
            <span>Marketplace</span>
          </nav>
          <span className="ah-px is-p2">P2 · Marketplace</span>
          <h1 className="ah-display">
            {g ? `${g.name} marketplace` : "Marketplace"} {open ? null : <span className="ah-px">Soon</span>}
          </h1>
          <p className="ah-lead">Coins, items, accounts and top-ups from sellers, on one marketplace.</p>
          <div className="mk-kinds" role="group" aria-label="What are you after?">
            {KINDS.map((x) => (
              <button key={x.key} type="button" className="ah-chip" aria-pressed={kind === x.key} onClick={() => setKind(x.key)}>
                <span aria-hidden="true">{x.icon}</span> {x.label}
              </button>
            ))}
            <Link className="ah-chip mk-boost" href={routes.boosting()}>
              <span aria-hidden="true">⚔️</span> Boosting
            </Link>
          </div>
        </div>
      </section>

      {games.length ? (
        <section className="mk-games-sec" aria-labelledby="mk-games-h">
          <div className="wrap">
            <h2 id="mk-games-h" className="ah-caps">
              Games
            </h2>
            <ul className="mk-games">
              {games.map((x) => (
                <li key={x.slug}>
                  <button
                    type="button"
                    className="mk-game"
                    aria-pressed={game === x.slug}
                    style={{ ["--acc" as string]: color(x.accent) }}
                    onClick={() => setGame(x.slug)}
                  >
                    <span className="mk-game-art" aria-hidden="true">
                      <StageArt d={x} />
                    </span>
                    <b>{x.name}</b>
                  </button>
                </li>
              ))}
            </ul>
          </div>
        </section>
      ) : null}

      <section className="mk-body" aria-label="Offers">
        <div className="wrap mk-grid">
          <aside className="ah-panel mk-filter" aria-labelledby="mk-f-h">
            <h2 id="mk-f-h" className="ah-h3">
              Filter
            </h2>
            <fieldset disabled={!open}>
              <legend>Region</legend>
              {REGIONS.map((r) => (
                <label key={r} className="chk">
                  <input type="checkbox" name="region" value={r} /> {r}
                </label>
              ))}
            </fieldset>
            <fieldset disabled={!open}>
              <legend>Budget</legend>
              <input type="number" min={0} inputMode="decimal" placeholder="Max price" aria-label="Max price" />
            </fieldset>
            <fieldset disabled={!open}>
              <legend>Sellers</legend>
              <label className="chk">
                <input type="checkbox" name="online" /> Online now
              </label>
            </fieldset>
            {open ? null : <p className="muted mk-f-note">Filters switch on when the first offers go live.</p>}
          </aside>

          <div className="mk-results">
            <div className="mk-bar">
              <label className="search">
                <Icon name="search" size={18} />
                <input type="search" placeholder={`Search ${k.label.toLowerCase()}`} aria-label="Search offers" disabled={!open} />
              </label>
              <label className="mk-sort">
                Sort{" "}
                <select disabled={!open} defaultValue="rec">
                  <option value="rec">Recommended</option>
                  <option value="low">Price: low to high</option>
                  <option value="high">Price: high to low</option>
                </select>
              </label>
            </div>
            <p className="mk-count" aria-live="polite">
              {g ? `${g.name} · ` : ""}
              {k.label} · <b>0 offers</b>
            </p>
            <div className="mk-empty">
              <span className="mk-empty-ic" aria-hidden="true">
                {k.icon}
              </span>
              <h3 className="ah-h3">No offers yet</h3>
              <p className="ah-body">
                The marketplace is not open yet. When it opens, sellers list their {k.label.toLowerCase()}
                {g ? ` for ${g.name}` : ""} here and you buy through Gamers House.
              </p>
              <div className="hub-cta">
                <Link className={btn("primary")} href={routes.boosting()}>
                  Go to Boosting <Icon name="arrow" size={16} />
                </Link>
                {dc ? (
                  <a className={btn("ghost")} href={dc} target="_blank" rel="noopener">
                    Want to sell? Ask on Discord
                  </a>
                ) : null}
              </div>
            </div>
          </div>
        </div>
      </section>

      <section aria-labelledby="mk-how" className="alt">
        <div className="wrap">
          <div className="ah-sec-head">
            <h2 id="mk-how" className="ah-h2">
              How it will work
            </h2>
          </div>
          <ol className="mk-steps">
            {STEPS.map((x, i) => (
              <li key={x.a} className="ah-panel">
                <span className="ah-diamond is-p2">
                  <b>{i + 1}</b>
                </span>
                <h3 className="ah-h3">{x.a}</h3>
                <p className="ah-body">{x.b}</p>
              </li>
            ))}
          </ol>
        </div>
      </section>
    </div>
  );
}
