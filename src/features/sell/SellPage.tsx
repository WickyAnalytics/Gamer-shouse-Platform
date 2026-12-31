"use client";
import Link from "next/link";
import { useEffect, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { features } from "@/lib/features";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { rememberWorkspace } from "@/lib/workspace";
import { supabase } from "@/lib/supabase/client";
import { marketGames } from "@/lib/supabase/table-reads";
import * as M from "@/lib/supabase/rpc/market";
import type { MarketGame, MySeller } from "@/lib/supabase/rpc/market";
import { IdentityNotice } from "@/features/identity/IdentityNotice";
import { myIdentity } from "@/lib/supabase/rpc/identity";
import { SellerOffers } from "./SellerOffers";
import { feeText, RankLadder, SellerRank } from "./SellerRank";
import { SellerSales } from "./SellerSales";
import { SellerShop } from "./SellerShop";
import { money } from "./lib";

// Sell on Gamer's House (22_seller_market.sql). One page for the whole seller journey: sign in → apply → wait for an
// admin → list offers at your own price → deliver sales → get paid after the buyer confirms. The page is reachable
// before the marketplace opens to buyers, so approved sellers can prepare their offers.

export const SELLER_KEY = ["my-seller"] as const;
type Tab = "offers" | "sales" | "shop";

export function SellPage() {
  const auth = useAuth();
  const openLogin = useUi((u) => u.openLogin);
  const uid = auth.session?.user.id ?? "";
  const me = useQuery({
    queryKey: [...SELLER_KEY, uid],
    queryFn: M.mySeller,
    enabled: !!uid && auth.ready,
    retry: false,
  });
  // an active seller's sales page is one of their first pages (access.ts homeFor)
  const sells = auth.seller?.status === "active";
  useEffect(() => {
    if (sells) rememberWorkspace(uid, "seller");
  }, [sells, uid]);
  if (!auth.ready) return <div className="wrap narrow sell" aria-busy="true" style={{ minHeight: "60vh" }} />;
  return (
    <div className="wrap sell">
      <header className="sell-head">
        <span className="ah-pixel">Player 2 · Sellers</span>
        <h1>Sell on Gamer&apos;s House</h1>
        <p className="lead">
          List coins, items, accounts and top-ups at your own price. Buyers pay us first, you deliver, and we pay you
          once the buyer confirms.
        </p>
        {!features.marketplace ? (
          <p className="sell-soon">
            <span className="ah-px is-lv">Soon</span> The marketplace is not open to buyers yet. Apply now and prepare
            your offers: they go live the day it opens.
          </p>
        ) : null}
      </header>
      {!auth.session ? (
        <section className="sell-card" aria-labelledby="sell-in">
          <h2 id="sell-in">Sign in to start</h2>
          <p>You need a Gamer&apos;s House account with a confirmed e-mail to apply.</p>
          <button className={btn("primary")} onClick={() => void openLogin("in")}>
            Sign in or create account
          </button>
          <HowSelling />
        </section>
      ) : me.error ? (
        <p className="err">{M.marketFriendly(me.error)}</p>
      ) : !me.data ? (
        <p className="muted" aria-busy="true">
          Loading…
        </p>
      ) : me.data.seller ? (
        <SellerHome me={me.data} />
      ) : (
        <Applicant me={me.data} />
      )}
    </div>
  );
}

function HowSelling() {
  return (
    <ol className="mk-steps sell-steps">
      <li>
        <span className="ah-diamond is-p2" aria-hidden="true">
          <b>1</b>
        </span>
        <b>Apply</b>
        <span>Tell us what you sell. An admin checks and approves sellers.</span>
      </li>
      <li>
        <span className="ah-diamond is-p2" aria-hidden="true">
          <b>2</b>
        </span>
        <b>List at your price</b>
        <span>Pick the game and category, set your price and stock. Offers go live at once.</span>
      </li>
      <li>
        <span className="ah-diamond is-p2" aria-hidden="true">
          <b>3</b>
        </span>
        <b>Deliver, then get paid</b>
        <span>The buyer pays us first. You deliver; we pay you after they confirm.</span>
      </li>
    </ol>
  );
}

// ── not a seller yet: apply, or see the application ──
function Applicant({ me }: { me: MySeller }) {
  const qc = useQueryClient();
  const a = me.application;
  const games = useQuery({
    queryKey: ["mk-games-public"],
    queryFn: async () => (await marketGames(supabase())) as MarketGame[],
  });
  const [busy, setBusy] = useState(false);
  const [again, setAgain] = useState(false);
  const reload = () => qc.invalidateQueries({ queryKey: SELLER_KEY });

  if (a?.status === "pending")
    return (
      <section className="sell-card" aria-labelledby="sell-wait">
        <h2 id="sell-wait">Your application is waiting</h2>
        <p>
          Sent {new Date(a.created_at).toLocaleDateString()}. An admin will look at it soon; this page changes as soon
          as you are approved.
        </p>
        <button
          className={btn("ghost sm")}
          onClick={async () => {
            if (!confirm("Withdraw your seller application?")) return;
            try {
              await M.withdrawSellerApplication();
              toast("Application withdrawn");
              await reload();
            } catch (e) {
              toast(M.marketFriendly(e), true);
            }
          }}
        >
          Withdraw application
        </button>
      </section>
    );
  if (a?.status === "rejected" && !again)
    return (
      <section className="sell-card" aria-labelledby="sell-no">
        <h2 id="sell-no">Your application was not approved</h2>
        {a.decision_note ? <p>Note from the team: {a.decision_note}</p> : null}
        <p className="muted">You can apply again with more details, or ask us on Discord.</p>
        <button className={btn("primary sm")} onClick={() => setAgain(true)}>
          Apply again
        </button>
      </section>
    );

  const list = games.data ?? [];
  return (
    <section className="sell-card" aria-labelledby="sell-apply">
      <h2 id="sell-apply">Apply to sell</h2>
      <form
        className="stack-f sell-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget);
          const picked = f.getAll("game").map(String);
          const other = String(f.get("other") || "")
            .split(",")
            .map((x) => x.trim())
            .filter(Boolean);
          setBusy(true);
          try {
            await M.applyAsSeller({
              games: [...picked, ...other],
              sells: String(f.get("sells") || ""),
              experience: String(f.get("experience") || ""),
              discord: String(f.get("discord") || ""),
              note: String(f.get("note") || ""),
            });
            toast("Application sent. We will get back to you.");
            await reload();
          } catch (err) {
            toast(M.marketFriendly(err), true);
          } finally {
            setBusy(false);
          }
        }}
      >
        <fieldset>
          <legend>Games you sell for</legend>
          {list.length ? (
            <div className="sell-games">
              {list.map((g) => (
                <label key={g.slug} className="chk sell-game">
                  <input type="checkbox" name="game" value={g.name} /> {g.name}
                </label>
              ))}
            </div>
          ) : null}
          <label>
            {list.length ? "Other games (comma separated)" : "Games (comma separated)"}
            <input name="other" maxLength={400} placeholder="Aion 2, World of Warcraft" required={!list.length} />
          </label>
        </fieldset>
        <label>
          What do you want to sell?
          <textarea
            name="sells"
            rows={3}
            maxLength={1000}
            required
            placeholder="e.g. Kinah on EU servers, rare skins, leveled accounts"
          />
        </label>
        <label>
          Your experience (optional)
          <textarea
            name="experience"
            rows={3}
            maxLength={2000}
            placeholder="Where you sold before, how long, your volume"
          />
        </label>
        <label>
          Discord username
          <input name="discord" maxLength={80} required autoComplete="off" />
        </label>
        <label>
          Anything else (optional)
          <input name="note" maxLength={1000} />
        </label>
        <p className="muted">
          Approved sellers set their own prices. Gamer&apos;s House keeps a commission on each sale and pays you after
          the buyer confirms delivery.
        </p>
        {me.ranks ? (
          <details>
            <summary>What selling costs</summary>
            <p className="muted">
              Your rank comes from your completed sales of the last 60 days. Everybody starts at Bronze.
            </p>
            <RankLadder ranks={me.ranks} />
          </details>
        ) : null}
        <button className={btn("primary")} disabled={busy}>
          Send application
        </button>
      </form>
      <HowSelling />
    </section>
  );
}

// ── an approved seller ──
function SellerHome({ me }: { me: MySeller }) {
  const s = me.seller!;
  const [tab, setTab] = useState<Tab>("offers");
  const tabs: [Tab, string][] = [
    ["offers", `Offers (${me.listings.length})`],
    ["sales", "Sales"],
    ["shop", "Shop & payouts"],
  ];
  const off = s.status !== "active";
  const uid = useAuth((x) => x.session?.user.id ?? "");
  const identity = useQuery({ queryKey: ["my-identity", uid], queryFn: myIdentity, retry: false });
  return (
    <>
      <div className="sell-top">
        <div>
          <h2>{s.display_name}</h2>
          <p className="muted">
            Seller since {new Date(s.created_at).toLocaleDateString()} · {+s.commission_percent}% commission ·{" "}
            {me.protection_days}-day buyer protection
          </p>
        </div>
        <dl className="sell-money">
          <div>
            <dt>On hold</dt>
            <dd>{money(me.balance.pending)}</dd>
          </div>
          <div>
            <dt>Ready to pay</dt>
            <dd>
              <b>{money(me.balance.available)}</b>
              {s.rank && +(s.payout_fee ?? 0) > 0 ? (
                <small className="muted sell-fee">
                  {money(+me.balance.available - +s.payout_fee!)} after the {feeText(s.rank)} payout fee
                </small>
              ) : null}
            </dd>
          </div>
          <div>
            <dt>Paid to you</dt>
            <dd>{money(me.balance.paid_out)}</dd>
          </div>
        </dl>
      </div>
      {off ? (
        <p className="sell-banner" role="alert">
          <b>Your seller account is suspended.</b> Your offers are hidden and you can&apos;t add new ones
          {s.status_reason ? `: ${s.status_reason}` : ""}. Contact support to sort it out. You can still deliver paid
          sales.
        </p>
      ) : null}
      <SellerRank me={me} />
      <IdentityNotice state={identity.data?.state} what="put offers live" />
      <div className="ah-tabs is-p2 sell-tabs" role="tablist" aria-label="Seller">
        {tabs.map(([k, l]) => (
          <button
            key={k}
            type="button"
            role="tab"
            className="ah-tab"
            aria-selected={tab === k}
            onClick={() => setTab(k)}
          >
            {l}
          </button>
        ))}
      </div>
      <div role="tabpanel" aria-label={tabs.find((t) => t[0] === tab)?.[1]}>
        {tab === "offers" ? <SellerOffers me={me} disabled={off} /> : null}
        {tab === "sales" ? <SellerSales protectionDays={me.protection_days} /> : null}
        {tab === "shop" ? <SellerShop me={me} disabled={off} /> : null}
      </div>
      <p className="muted sell-foot">
        Questions about a sale or a payout? <Link href={routes.track()}>Track an order</Link> or open the chat.
      </p>
    </>
  );
}
