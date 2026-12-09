"use client";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { StaffGate } from "@/features/admin/StaffGate";
import { runAdminAction } from "@/features/admin/actions";
import { useReloadStore } from "@/features/catalog/use-store";
import * as H from "@/lib/supabase/rpc/hub";
import { discordBotStatus, setDiscordBot } from "@/lib/supabase/rpc/teams";
import { setTurnstile, turnstileStatus } from "@/lib/supabase/rpc/spam";
import { routes } from "@/lib/routes";
import { num, sumOf, usd } from "./lib";

type OvTeam = {
  id: string; name: string; slug: string; is_host?: boolean; listed?: boolean; members: number; boosters: number;
  orders: number; open_orders: number; revenue: number; unpaid_clients: number; paid_out: number; house_percent: number;
};
type Overview = { teams?: OvTeam[]; orders_total: number; clients: number; admins?: string[] };
type Bot = { enabled?: boolean; url?: string } | null;
type Ts = { forms?: boolean; auth?: boolean; site_key?: string; has_secret?: boolean; passes_24h?: number } | null;

/** The platform Admin page (legacy panels.renderAdmin): every team, orders and payouts, the Discord bot and Turnstile. */
export function AdminPage() {
  const auth = useAuth();
  return (
    <StaffGate
      ok={auth.isPlatform}
      title="Admin"
      text="This page is for platform admins. Team owners manage their own boosters and payouts in the Team hub."
      signedOutText="Sign in as the platform owner."
    >
      <Admin />
    </StaffGate>
  );
}

function Admin() {
  const qc = useQueryClient();
  const router = useRouter();
  const reloadStore = useReloadStore();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const key = ["admin-overview", uid];
  const q = useQuery({
    queryKey: key,
    queryFn: async () => ({
      ov: await H.overview<Overview>(),
      bot: (await discordBotStatus().catch(() => null)) as Bot,
      ts: (await turnstileStatus<Ts>().catch(() => null)) as Ts,
    }),
  });
  const reload = () => qc.refetchQueries({ queryKey: key });
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    try {
      await fn();
      toast(ok);
      await reload();
      return true;
    } catch (e) {
      toast((e as Error).message, true);
      return false;
    }
  };
  if (q.error) {
    const m = (q.error as Error).message;
    return (
      <section className="wrap hub">
        <div className="hub-err" role="alert">
          {/function|does not exist|schema cache|404/i.test(m) ? "Run supabase/06_payouts.sql in Supabase → SQL Editor, then reload." : m}
        </div>
      </section>
    );
  }
  if (!q.data)
    return (
      <section className="wrap hub">
        <p className="muted">Loading…</p>
      </section>
    );
  const { ov: o, bot, ts } = q.data;
  const T = o.teams ?? [];
  const openHub = (id?: string) => {
    try {
      sessionStorage.setItem("gh_hub_team", id || T[0]?.id || "");
    } catch {}
    router.push(routes.hub());
  };
  return (
    <section className="wrap hub">
      <div className="hub-head">
        <div>
          <h1>Admin</h1>
          <p className="muted">Every team, every order, every payout, in one place.</p>
        </div>
        <div className="hub-tools">
          <button className={btn("ghost sm")} onClick={() => void reload()}>
            <Icon name="clock" size={16} /> Refresh
          </button>
        </div>
      </div>
      <div className="hub-kpi">
        <div className="kt"><span>Teams</span><b>{T.length}</b><small>{T.filter((t) => t.listed).length} visible to clients</small></div>
        <div className="kt"><span>Orders</span><b>{num(o.orders_total)}</b><small>{num(sumOf(T, "open_orders"))} open now</small></div>
        <div className="kt ok"><span>Completed revenue</span><b>{usd(sumOf(T, "revenue"))}</b><small>{usd(sumOf(T, "unpaid_clients"))} still unpaid by clients</small></div>
        <div className="kt gold"><span>Paid to boosters</span><b>{usd(sumOf(T, "paid_out"))}</b><small>{num(o.clients)} client accounts</small></div>
      </div>
      <h2 className="sec-h">Teams</h2>
      <div className="hub-table">
        <table className="lg">
          <thead><tr><th>Team</th><th className="r">Boosters</th><th className="r">Orders</th><th className="r">Open</th><th className="r">Revenue</th><th className="r">Clients owe</th><th className="r">Paid out</th><th className="r">House %</th><th /></tr></thead>
          <tbody>
            {T.map((t) => (
              <tr key={t.id} data-tid={t.id}>
                <td>
                  <b>{t.name}</b> {t.is_host ? <span className="badge plan">main</span> : null}
                  {t.listed ? null : <> <span className="badge-hidden">hidden</span></>}
                  <br />
                  <small className="muted">{t.slug} · {t.members} members</small>
                </td>
                <td className="r">{t.boosters}</td><td className="r">{t.orders}</td><td className="r">{t.open_orders}</td>
                <td className="r">{usd(t.revenue)}</td><td className="r">{usd(t.unpaid_clients)}</td><td className="r">{usd(t.paid_out)}</td>
                <td className="r">
                  <input
                    className="fee-in"
                    type="number"
                    min="0"
                    max="100"
                    step="any"
                    defaultValue={t.house_percent}
                    aria-label={`House percent for ${t.name}`}
                    onBlur={(e) => +e.target.value !== +t.house_percent && void run(() => H.setTeamHouse(t.id, +e.target.value || 0), "Saved")}
                  />
                </td>
                <td className="r nw">
                  <button className={btn("ghost sm")} onClick={() => openHub(t.id)}>Open hub</button>{" "}
                  <button className={btn("ghost sm")} onClick={async () => { await runAdminAction("edit-team", t.id); await reloadStore(); await reload(); }}>Edit</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="muted tiny">“House %” is the part of every order of that team that is kept before boosters are paid. Leave 0 if you are the team.</p>
      <h2 className="sec-h">Shortcuts</h2>
      <div className="hub-grid">
        <Link className="hub-card" href={routes.dashboard()}><b>Orders board</b><span>Pending, in progress, completed, archive</span></Link>
        <button className="hub-card" onClick={() => openHub()}><b>Ledger and payouts</b><span>Split orders between boosters and pay them</span></button>
        <button className="hub-card" onClick={async () => { await runAdminAction("add-team"); await reload(); }}><b>Add a team</b><span>Open the store to another boosting team</span></button>
        <button className="hub-card" onClick={() => void runAdminAction("discounts")}><b>Discount codes</b><span>Create and switch off codes</span></button>
        <button className="hub-card" onClick={() => void runAdminAction("edit-site")}><b>Site, logo and icons</b><span>Brand, banner, headline, favicon</span></button>
        <button className="hub-card" onClick={() => void runAdminAction("team")}><b>Teams and Discord</b><span>Members, webhook, invite links</span></button>
      </div>
      <h2 className="sec-h">Discord bot (one message per order, with buttons)</h2>
      <BotForm bot={bot} run={run} />
      <h2 className="sec-h">Spam protection (Cloudflare Turnstile)</h2>
      {ts ? <TsForm ts={ts} run={run} /> : <p className="muted">Run <code>supabase/08_turnstile.sql</code> in Supabase → SQL Editor, then reload this page.</p>}
      <h2 className="sec-h">Platform admins</h2>
      <p className="muted">
        {(o.admins ?? []).join(", ") || "none"}. Add, change or remove admins on <Link href={routes.roles()}>Team &amp; roles</Link>.
      </p>
    </section>
  );
}

type Run = (fn: () => Promise<unknown>, ok: string) => Promise<boolean>;
function BotForm({ bot, run }: { bot: Bot; run: Run }) {
  const on = !!bot?.enabled;
  return (
    <form
      id="bot-form"
      className="card stack-f"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
        if (await run(() => setDiscordBot(f.url!.value.trim(), f.secret!.value), "Discord bot saved")) f.secret!.value = "";
      }}
    >
      <p className="muted">
        {on ? (
          <>
            <span className="badge s-completed">On</span> Orders are posted by the bot. {bot?.url ? <small>{bot.url}</small> : null}
          </>
        ) : (
          <>
            <span className="badge s-pending">Off</span> Orders use the team webhooks. Follow docs/DISCORD.md, then paste the two values below.
          </>
        )}
      </p>
      <div className="two">
        <label>Edge Function URL<input name="url" placeholder="https://xxxx.supabase.co/functions/v1/discord" autoComplete="off" /></label>
        <label>Shared secret (the same value as the sync secret you set for the bot)<input name="secret" type="password" autoComplete="off" /></label>
      </div>
      <div className="row l">
        <button className={btn("primary sm")} type="submit">{on ? "Update bot" : "Turn the bot on"}</button>
        {on ? (
          <button
            className={btn("ghost sm") + " danger-b"}
            type="button"
            onClick={() => confirm("Turn the Discord bot off? Orders go back to the team webhooks.") && void run(() => setDiscordBot("", ""), "Bot turned off")}
          >
            Turn off
          </button>
        ) : null}
      </div>
      <p className="err" id="bot-msg" role="status" />
    </form>
  );
}

export function TsForm({ ts, run }: { ts: NonNullable<Ts>; run: Run }) {
  const [busy, setBusy] = useState(false);
  return (
    <form
      id="ts-form"
      className="card stack-f"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
        setBusy(true);
        await run(() => setTurnstile(f.site!.value.trim(), f.secret!.value.trim(), f.forms!.checked, f.auth!.checked), "Spam protection saved");
        setBusy(false);
      }}
    >
      <p className="muted">
        {ts.forms ? (
          <><span className="badge s-completed">On</span> Orders, custom requests and the first chat message need the check.</>
        ) : (
          <><span className="badge s-pending">Off</span> Nobody is asked for the check.</>
        )}{" "}
        {ts.passes_24h ? `${+ts.passes_24h} checks passed in the last 24 hours.` : ""} Setup: <i>docs/SETUP.md → v8</i>.
      </p>
      <div className="two">
        <label>Site key (public)<input name="site" defaultValue={ts.site_key || ""} placeholder="0x4AAAA…" autoComplete="off" /></label>
        <label>
          Secret key {ts.has_secret ? <small className="muted">(saved, leave empty to keep it)</small> : null}
          <input name="secret" type="password" autoComplete="off" />
        </label>
      </div>
      <label className="chk"><input type="checkbox" name="forms" defaultChecked={!!ts.forms} /> Check orders, custom requests and the first chat message</label>
      <label className="chk"><input type="checkbox" name="auth" defaultChecked={!!ts.auth} /> Check sign-up and sign-in. Tick this only after you turned on CAPTCHA protection in Supabase → Authentication → Attack Protection with the same keys</label>
      <div className="row l"><button className={btn("primary sm")} type="submit" disabled={busy}>Save</button></div>
      <p className="err" id="ts-msg" role="status" />
    </form>
  );
}
