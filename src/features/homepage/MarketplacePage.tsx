"use client";
import Link from "next/link";
import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { routes } from "@/lib/routes";
import { color } from "@/lib/color";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { features } from "@/lib/features";
import { backendEnabled } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";
import { marketGames } from "@/lib/supabase/table-reads";
import {
  deliveryText,
  marketFriendly,
  marketOffers,
  type MarketGame,
  type MarketKind,
  type MarketOffer,
} from "@/lib/supabase/rpc/market";
import { can, useAuth } from "@/features/auth/store";
import { StageArt } from "@/features/catalog/components/GameArt";
import type { GameRow } from "@/features/catalog/types";
import { money, REGIONS } from "@/features/sell/lib";
import { BuyDialog } from "./BuyDialog";

type GameData = GameRow["data"];
type KindKey = MarketKind | "all";
const KINDS: { key: KindKey; icon: string; label: string }[] = [
  { key: "all", icon: "✨", label: "All offers" },
  { key: "currency", icon: "🪙", label: "Coins" },
  { key: "item", icon: "🎒", label: "Items" },
  { key: "account", icon: "👤", label: "Accounts" },
  { key: "topup", icon: "🎁", label: "Top-ups & gift cards" },
];
const STEPS = [
  {
    a: "Sellers list offers",
    b: "Sellers put up their own offers and prices. The house runs the games and categories.",
  },
  { a: "You pay us first", b: "Your money stays with Gamers House while the seller delivers." },
  {
    a: "Confirm and the seller is paid",
    b: "Tell us it arrived and the seller gets paid. Something wrong? Report a problem before the protection period ends.",
  },
];
type Sort = "rec" | "low" | "high" | "fast";
/** Market games and catalog games share slugs when the team names them the same; the catalog gives the art. */
type Tile = { slug: string; name: string; art?: GameData };

/** Marketplace (Player 2): categories, games, filters and live seller offers (22_seller_market.sql). Buyers see
 *  offers once features.marketplace is on; until then staff with Catalog or Users see a preview so they can check
 *  the offers sellers prepared. Nothing here is made up: with no offers the list says so. */
export function MarketplacePage({ games }: { games: GameData[] }) {
  const auth = useAuth();
  const staff = !!auth.access.owner || can(auth, "catalog") || can(auth, "users");
  const live = backendEnabled && (features.marketplace || staff);
  const preview = live && !features.marketplace;

  const mg = useQuery({
    queryKey: ["mk-games-public"],
    queryFn: async () => (await marketGames(supabase())) as MarketGame[],
    enabled: live,
    retry: false,
  });
  const offers = useQuery({
    queryKey: ["mk-offers"],
    queryFn: () => marketOffers(),
    enabled: live,
    retry: false,
    refetchInterval: () => (typeof document !== "undefined" && document.visibilityState === "visible" ? 60_000 : false),
  });

  const tiles: Tile[] = useMemo(() => {
    if (!live || !mg.data) return games.map((g) => ({ slug: g.slug, name: g.name ?? g.slug, art: g }));
    return mg.data
      .filter((g) => g.active)
      .map((g) => ({ slug: g.slug, name: g.name, art: games.find((c) => c.slug === g.slug) }));
  }, [live, mg.data, games]);

  const [kind, setKind] = useState<KindKey>("all");
  const [pick, setPick] = useState("");
  const game = tiles.some((t) => t.slug === pick) ? pick : (tiles[0]?.slug ?? "");
  const [cat, setCat] = useState("");
  const [regions, setRegions] = useState<string[]>([]);
  const [max, setMax] = useState("");
  const [q, setQ] = useState("");
  const [sort, setSort] = useState<Sort>("rec");
  const [buy, setBuy] = useState<MarketOffer | null>(null);

  const g = tiles.find((x) => x.slug === game);
  const k = KINDS.find((x) => x.key === kind)!;
  const all = offers.data ?? [];
  const inGame = all.filter((o) => o.game === game && (kind === "all" || o.kind === kind));
  const cats = [...new Map(inGame.map((o) => [o.category_id, o.category])).entries()];
  const catOk = cats.some(([id]) => id === cat) ? cat : "";
  const needle = q.trim().toLowerCase();
  const list = inGame
    .filter((o) => !catOk || o.category_id === catOk)
    .filter((o) => !regions.length || regions.includes(o.region || "Global"))
    .filter((o) => !max || o.price <= +max)
    .filter(
      (o) =>
        !needle || `${o.title} ${o.category} ${o.seller.name} ${o.description ?? ""}`.toLowerCase().includes(needle),
    );
  if (sort !== "rec")
    list.sort((a, b) =>
      sort === "low"
        ? a.price - b.price
        : sort === "high"
          ? b.price - a.price
          : (a.delivery_minutes ?? 1e9) - (b.delivery_minutes ?? 1e9),
    );
  else list.sort((a, b) => b.seller.sales - a.seller.sales || a.price - b.price);

  const what = kind === "all" ? "offers" : k.label.toLowerCase();
  const loading = live && offers.isPending;
  const failed = live && (offers.isError || mg.isError);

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
            {g ? `${g.name} marketplace` : "Marketplace"}{" "}
            {features.marketplace ? null : <span className="ah-px">Soon</span>}
          </h1>
          <p className="ah-lead">Coins, items, accounts and top-ups from sellers, on one marketplace.</p>
          <div className="mk-kinds" role="group" aria-label="What are you after?">
            {KINDS.map((x) => (
              <button
                key={x.key}
                type="button"
                className="ah-chip"
                aria-pressed={kind === x.key}
                onClick={() => setKind(x.key)}
              >
                <span aria-hidden="true">{x.icon}</span> {x.label}
              </button>
            ))}
            <Link className="ah-chip mk-boost" href={routes.boosting()}>
              <span aria-hidden="true">⚔️</span> Boosting
            </Link>
          </div>
        </div>
      </section>

      {tiles.length ? (
        <section className="mk-games-sec" aria-labelledby="mk-games-h">
          <div className="wrap">
            <h2 id="mk-games-h" className="ah-caps">
              Games
            </h2>
            <ul className="mk-games">
              {tiles.map((x) => (
                <li key={x.slug}>
                  <button
                    type="button"
                    className="mk-game"
                    aria-pressed={game === x.slug}
                    style={x.art ? { ["--acc" as string]: color(x.art.accent) } : undefined}
                    onClick={() => setPick(x.slug)}
                  >
                    <span className="mk-game-art" aria-hidden="true">
                      {x.art ? <StageArt d={x.art} /> : <span className="mk-game-ini">{x.name.slice(0, 1)}</span>}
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
            <fieldset disabled={!live}>
              <legend>Category</legend>
              <select aria-label="Category" value={catOk} onChange={(e) => setCat(e.target.value)}>
                <option value="">All categories</option>
                {cats.map(([id, name]) => (
                  <option key={id} value={id}>
                    {name}
                  </option>
                ))}
              </select>
            </fieldset>
            <fieldset disabled={!live}>
              <legend>Region</legend>
              {REGIONS.map((r) => (
                <label key={r} className="chk">
                  <input
                    type="checkbox"
                    name="region"
                    value={r}
                    checked={regions.includes(r)}
                    onChange={(e) => setRegions((v) => (e.target.checked ? [...v, r] : v.filter((x) => x !== r)))}
                  />{" "}
                  {r}
                </label>
              ))}
            </fieldset>
            <fieldset disabled={!live}>
              <legend>Budget</legend>
              <input
                type="number"
                min={0}
                step="0.01"
                inputMode="decimal"
                placeholder="Max price per unit"
                aria-label="Max price per unit"
                value={max}
                onChange={(e) => setMax(e.target.value)}
              />
            </fieldset>
            {live ? null : <p className="muted mk-f-note">Filters switch on when the first offers go live.</p>}
          </aside>

          <div className="mk-results">
            {preview ? (
              <p className="mk-preview" role="note">
                <span className="ah-px is-lv">Staff preview</span> Buyers can&apos;t see these offers until the
                marketplace opens.
              </p>
            ) : null}
            <div className="mk-bar">
              <label className="search">
                <Icon name="search" size={18} />
                <input
                  type="search"
                  placeholder={`Search ${what}`}
                  aria-label="Search offers"
                  disabled={!live}
                  value={q}
                  onChange={(e) => setQ(e.target.value)}
                />
              </label>
              <label className="mk-sort">
                Sort{" "}
                <select disabled={!live} value={sort} onChange={(e) => setSort(e.target.value as Sort)}>
                  <option value="rec">Recommended</option>
                  <option value="low">Price: low to high</option>
                  <option value="high">Price: high to low</option>
                  <option value="fast">Fastest delivery</option>
                </select>
              </label>
            </div>
            <p className="mk-count" aria-live="polite">
              {g ? `${g.name} · ` : ""}
              {k.label} ·{" "}
              <b>
                {loading
                  ? "loading…"
                  : `${live ? list.length : 0} ${(live ? list.length : 0) === 1 ? "offer" : "offers"}`}
              </b>
            </p>
            {failed ? (
              <p className="err">{marketFriendly(offers.error || mg.error)}</p>
            ) : loading ? (
              <p className="muted" aria-busy="true">
                Loading offers…
              </p>
            ) : live && list.length ? (
              <ul className="mk-offers">
                {list.map((o) => (
                  <OfferCard key={o.id} o={o} onBuy={() => setBuy(o)} />
                ))}
              </ul>
            ) : (
              <div className="mk-empty">
                <span className="mk-empty-ic" aria-hidden="true">
                  {k.icon}
                </span>
                <h3 className="ah-h3">{live && inGame.length ? "No offers match" : "No offers yet"}</h3>
                <p className="ah-body">
                  {!live
                    ? `The marketplace is not open yet. When it opens, sellers list their ${what}${g ? ` for ${g.name}` : ""} here and you buy through Gamers House.`
                    : inGame.length
                      ? "Try another category, region or price, or clear the search."
                      : `Nobody sells ${what}${g ? ` for ${g.name}` : ""} yet. Check back soon, or be the first seller.`}
                </p>
                <div className="hub-cta">
                  <Link className={btn("primary")} href={routes.boosting()}>
                    Go to Boosting <Icon name="arrow" size={16} />
                  </Link>
                  <Link className={btn("ghost")} href={routes.sell()}>
                    Want to sell? Apply here
                  </Link>
                </div>
              </div>
            )}
          </div>
        </div>
      </section>

      <section aria-labelledby="mk-how" className="alt">
        <div className="wrap">
          <div className="ah-sec-head">
            <h2 id="mk-how" className="ah-h2">
              {features.marketplace ? "How it works" : "How it will work"}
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
      {buy ? <BuyDialog o={buy} onClose={() => setBuy(null)} /> : null}
    </div>
  );
}

function OfferCard({ o, onBuy }: { o: MarketOffer; onBuy: () => void }) {
  const since = new Date(o.seller.since);
  return (
    <li className="mk-offer ah-panel">
      <div className="mk-offer-main">
        <span className="mk-offer-cat">{o.category}</span>
        <h3 className="mk-offer-t">{o.title}</h3>
        {o.description ? <p className="mk-offer-d">{o.description}</p> : null}
        <ul className="mk-offer-meta" aria-label="Offer details">
          <li>
            <Icon name="clock" size={14} />{" "}
            {o.delivery_minutes ? `Delivers in ${deliveryText(o.delivery_minutes)}` : "Delivery time varies"}
          </li>
          <li>{o.region || "Global"}</li>
          <li>{o.stock.toLocaleString()} in stock</li>
          {o.min_qty > 1 ? <li>Min {o.min_qty.toLocaleString()}</li> : null}
        </ul>
      </div>
      <div className="mk-offer-seller">
        <b>{o.seller.name}</b>
        <small>
          {o.seller.sales
            ? `${o.seller.sales.toLocaleString()} ${o.seller.sales === 1 ? "sale" : "sales"}`
            : "New seller"}
          {isNaN(+since) ? "" : ` · since ${since.toLocaleDateString(undefined, { month: "short", year: "numeric" })}`}
        </small>
      </div>
      <div className="mk-offer-buy">
        <span className="mk-offer-p">
          <b>{money(o.price)}</b>
          {o.unit ? <small>per {o.unit}</small> : null}
        </span>
        <button
          type="button"
          className={btn("primary")}
          onClick={onBuy}
          aria-label={`Buy ${o.title} from ${o.seller.name}`}
        >
          Buy
        </button>
      </div>
    </li>
  );
}
