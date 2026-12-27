"use client";
import { orderKeys } from "@/features/orders/api";
import Link from "next/link";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { claimOrder, myOrders } from "@/lib/supabase/rpc/orders";
import { setMyDiscordId } from "@/lib/supabase/rpc/teams";
import { withdrawApplication } from "@/lib/supabase/rpc/roles";
import { money } from "@/features/pricing/lib/money";
import { useAuth } from "@/features/auth/store";
import { useShell } from "@/features/catalog/use-shell";
import { OrderCard } from "@/features/orders/OrderCard";
import type { ClientOrder } from "@/features/orders/types";
import type { SiteData } from "@/features/catalog/types";
import { openApply } from "./ApplyDialog";
import { ClientRank } from "./ClientRank";

/** My orders (legacy orders.renderAccount + app.paintAccount): orders, Discord link, add an earlier order, rewards. */
export function AccountPage() {
  const auth = useAuth();
  const shell = useShell();
  const openLogin = useUi((u) => u.openLogin);
  const uid = auth.session?.user.id ?? "";
  const q = useQuery({ queryKey: orderKeys.mine(uid), queryFn: async () => (await myOrders<ClientOrder>()) ?? [], enabled: !!uid && auth.ready, retry: false });
  const [did, setDid] = useState<{ msg: string; ok: boolean }>({ msg: "", ok: false });
  if (!auth.ready) return <div className="wrap narrow track account" aria-busy="true" />;
  if (!auth.session)
    return (
      <div className="wrap empty page-nf">
        <h1>My orders</h1>
        <p>Sign in or create an account to see your orders, confirm finished jobs and order faster.</p>
        <button className={btn("primary")} data-act="login" onClick={() => void openLogin("in")}>
          Sign in or create account
        </button>
      </div>
    );
  const orders = q.data ?? [];
  const name = auth.profile?.display_name,
    email = auth.session.user.email;
  const discordId = auth.profile?.discord_id || "";
  const reload = () => q.refetch();
  return (
    <div className="wrap narrow track account">
      <h1>My orders</h1>
      <p className="lead">
        {name || email || ""}
        {email && name ? <span className="muted"> · {email}</span> : null}
      </p>
      <form
        id="did-form"
        className="did-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const v = (e.currentTarget.elements.namedItem("did") as HTMLInputElement).value.trim();
          try {
            await setMyDiscordId(v);
            useAuth.setState((s) => ({ profile: s.profile ? { ...s.profile, discord_id: v } : s.profile }));
            setDid({ msg: v ? "Linked. The Discord buttons now know you." : "Unlinked.", ok: true });
          } catch (err) {
            setDid({ msg: (err as Error).message, ok: false });
          }
        }}
      >
        <label>
          Link your Discord <small className="muted">so the order buttons in Discord know it is you</small>
          <span className="did-row">
            <input name="did" defaultValue={discordId} inputMode="numeric" maxLength={25} autoComplete="off" placeholder="Your Discord user ID (a long number)" />
            <button className={btn("ghost sm")} type="submit">
              {discordId ? "Update" : "Link"}
            </button>
          </span>
        </label>
        <p className="muted did-help">In Discord: Settings → Advanced → Developer Mode on. Then right click your name → Copy User ID.</p>
        <p className={did.ok ? "err ok" : "err"} id="did-msg" role="status">
          {did.msg}
        </p>
      </form>
      <form
        id="claim-form"
        className="track-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = e.currentTarget,
            code = (f.elements.namedItem("code") as HTMLInputElement).value.trim();
          if (!code) return;
          try {
            await claimOrder(code);
            toast("Order added to your account");
            f.reset();
            await reload();
          } catch (err) {
            toast((err as Error).message || "Something went wrong", true);
          }
        }}
      >
        <input name="code" placeholder="Add an earlier order number" maxLength={40} autoComplete="off" aria-label="Order number" />
        <button className={btn("ghost")} type="submit">
          Add order
        </button>
      </form>
      {orders.length ? (
        <div className="kpis a-kpis">
          <div className="kpi">
            <b>{orders.filter((o) => o.status !== "completed" && o.status !== "cancelled").length}</b>
            <span>Active orders</span>
          </div>
          <div className="kpi k-wait">
            <b>{orders.filter((o) => o.status === "completed" && !o.client_confirmed_at).length}</b>
            <span>Waiting for your confirmation</span>
          </div>
          <div className="kpi k-paid">
            <b>{money(+orders.filter((o) => o.payment_status === "paid").reduce((n, o) => n + (+(o.total ?? 0) || 0), 0).toFixed(2))}</b>
            <span>Spent so far</span>
          </div>
        </div>
      ) : null}
      <div className="card apply-card">
        <b>Sell on the marketplace?</b> <span className="muted">List coins, items or accounts at your own price.</span>{" "}
        <Link className={btn("ghost sm")} href={routes.sell()}>
          Sell on Gamer&apos;s House
        </Link>
      </div>
      <ApplyCard isBooster={auth.memberships.length > 0} app={auth.access?.application as Application | null | undefined} games={shell.games.map((g) => g.data.name ?? "")} />
      <ClientRank>
        <Rewards site={shell.site} orders={orders} />
      </ClientRank>
      {q.isError ? <p className="err">{(q.error as Error).message} (run supabase/04_accounts.sql if this keeps happening)</p> : null}
      {q.isPending ? <p className="muted">Loading your orders…</p> : null}
      {q.isSuccess && !orders.length ? (
        <div className="empty">
          <h3>No orders yet</h3>
          <p>Pick a game, add services and send your order while signed in. It will show up here.</p>
          <Link className={btn("primary")} href={routes.games()}>
            Browse games
          </Link>
        </div>
      ) : null}
      {orders.map((o) => (
        <OrderCard key={o.code} o={o} discord={shell.site.discord} refresh={reload} />
      ))}
    </div>
  );
}

type Application = { status?: string; mode?: string; created_at?: string; decision_note?: string | null };
/** "Become a booster" on My orders (10_roles.sql). Hidden for people who already boost. */
function ApplyCard({ app, isBooster, games }: { app: Application | null | undefined; isBooster: boolean; games: string[] }) {
  const refreshRole = () => useAuth.getState().loadRole();
  if (app?.status === "pending")
    return (
      <div className="card apply-card">
        <b>Your booster application is being reviewed.</b>{" "}
        <span className="muted">
          {app.mode === "solo" ? "Solo booster" : "Joining a team"} · sent {app.created_at ? new Date(app.created_at).toLocaleDateString() : ""}
        </span>{" "}
        <button
          className={btn("ghost sm")}
          data-act="withdraw-application"
          onClick={async () => {
            if (!confirm("Withdraw your booster application?")) return;
            try {
              await withdrawApplication();
              await refreshRole();
              toast("Application withdrawn");
            } catch (e) {
              toast((e as Error).message || "Something went wrong", true);
            }
          }}
        >
          Withdraw
        </button>
      </div>
    );
  if (isBooster) return null;
  if (app?.status === "approved")
    return (
      <div className="card apply-card">
        <b>You&apos;re a booster now.</b> Sign out and in again if the Team hub doesn&apos;t show yet.{" "}
        <Link className={btn("ghost sm")} href={routes.hub()}>
          Team hub
        </Link>{" "}
        <Link className={btn("ghost sm")} href={routes.jobs()}>
          Job board
        </Link>
      </div>
    );
  return (
    <div className="card apply-card">
      <b>Want to boost with us?</b>{" "}
      <span className="muted">
        {app?.status === "rejected" ? `Your last application was not accepted${app.decision_note ? `: ${app.decision_note}` : ""}. You can apply again.` : "Work solo or bring your team. Tell us what you play."}
      </span>{" "}
      <button className={btn("primary sm")} data-act="apply-booster" onClick={() => openApply(games)}>
        Become a booster
      </button>
    </div>
  );
}

function Rewards({ site, orders }: { site: SiteData; orders: ClientOrder[] }) {
  const tiers = ((site.rewards as string[] | undefined) || [])
    .map((l) => {
      const [x, ...y] = String(l).split("|");
      return { at: parseFloat(x ?? ""), text: y.join("|").trim() };
    })
    .filter((t) => isFinite(t.at))
    .sort((p, q) => p.at - q.at);
  if (!tiers.length) return null;
  const spent = orders.filter((o) => o.payment_status === "paid").reduce((n, o) => n + (+(o.total ?? 0) || 0), 0),
    next = tiers.find((t) => t.at > spent);
  const pct = Math.min(100, Math.round((100 * spent) / tiers[tiers.length - 1]!.at));
  return (
    <section className="rewards-box">
      <h2>Your rewards</h2>
      <p>
        You have spent <b>{money(+spent.toFixed(2))}</b> on paid orders.
        {next ? (
          <>
            {" "}
            <b>{money(+(next.at - spent).toFixed(2))}</b> more unlocks: {next.text}.
          </>
        ) : (
          " You unlocked every reward."
        )}
      </p>
      <div className="pbar" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct}>
        <i style={{ width: `${pct}%` }} />
      </div>
      <ol className="ladder">
        {tiers.map((t, i) => (
          <li key={i} className={spent >= t.at ? "on" : undefined}>
            <b>{money(t.at)}</b>
            <span>{t.text}</span>
            <em>{spent >= t.at ? "Unlocked" : "Locked"}</em>
          </li>
        ))}
      </ol>
    </section>
  );
}
