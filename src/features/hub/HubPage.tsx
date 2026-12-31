"use client";
import { useMemo, useState } from "react";
import Link from "next/link";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { useMe } from "@/features/auth/use-me";
import { canOpen, canPayBoosters, has, seesMoney, takesJobs } from "@/lib/access";
import { useStore } from "@/features/catalog/use-store";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { RoleGate } from "@/features/auth/RoleGate";
import { ToJobs } from "@/features/auth/ToJobs";
import * as H from "@/lib/supabase/rpc/hub";
import { routes } from "@/lib/routes";
import { openAssign, openBoosterForm, openImport, openJoin, openSplit } from "./HubDialogs";
import {
  batchText, countFilter, day, download, filterLedger, fmt, ledgerCsv, num, rstate, STATE, sumOf, usd,
  type Balance, type Batch, type HubFilter, type LedgerRow,
} from "./lib";

const store = {
  get: (k: string, d: string) => {
    try {
      return localStorage.getItem(k) || d;
    } catch {
      return d;
    }
  },
  set: (k: string, v: string) => {
    try {
      localStorage.setItem(k, v);
    } catch {}
  },
};

/** Teams the signed-in person may open in the hub (legacy panels.myTeams / roleIn). */
export function useMyTeams() {
  const auth = useAuth();
  const teams = useStore().data?.teams ?? [];
  // the Payouts permission opens every team's hub: it finalizes and pays (46). Reports reads them all
  const all = has(useMe(), "payouts", "reports");
  // a plain booster has no hub (47); a leader opens the teams they lead
  const list = all ? teams : teams.filter((t) => auth.memberships.some((m) => m.team_id === t.id && m.role !== "booster"));
  const roleIn = (tid: string) => (auth.isPlatform ? "owner" : auth.memberships.find((m) => m.team_id === tid)?.role || null);
  return { list, roleIn };
}

export function HubPage() {
  const { list } = useMyTeams();
  const me = useMe();
  if (!canOpen(routes.hub(), me) && takesJobs(me) && !me.mfaPending) return <ToJobs />;
  return (
    <RoleGate path={routes.hub()} title="Team hub">
      {list.length ? <Hub /> : <div className="wrap empty page-nf" aria-busy="true" />}
    </RoleGate>
  );
}

type Tab = "ledger" | "boosters" | "payouts" | "mine";

function Hub() {
  const auth = useAuth();
  const qc = useQueryClient();
  const st = useStore().data;
  const { list: tl, roleIn } = useMyTeams();
  const uid = auth.session?.user.id ?? "";
  const [team, setTeam] = useState(() => {
    let want = "";
    try {
      want = sessionStorage.getItem("gh_hub_team") || "";
      sessionStorage.removeItem("gh_hub_team");
    } catch {}
    return (tl.find((t) => t.id === want) || tl.find((t) => t.id === auth.team?.id) || tl[0])!.id;
  });
  const [tab, setTab] = useState<Tab>("ledger");
  const [filter, setFilter] = useState<HubFilter>("todo");
  const [q, setQ] = useState("");
  const [sel, setSel] = useState<Set<string>>(new Set());
  const [pick, setPick] = useState<Set<string> | null>(null);
  const [fx, setFx] = useState(() => store.get("gh_fx", "55"));
  const [cur, setCur] = useState(() => store.get("gh_cur", "EGP"));
  const [fee, setFee] = useState("0");
  const [note, setNote] = useState("");
  // two different rights: leading the team (add and edit its boosters) and handling its money (Payouts permission)
  const lead = ["owner", "admin"].includes(roleIn(team) ?? "");
  const me = useMe();
  const money = canPayBoosters(me);
  const adm = lead || has(me, "payouts", "reports");
  const prices = seesMoney(me); // 48: a team leader sees who worked and what they earn, not what the client paid
  const games = rowsOf({ items: st?.catalog.items ?? [] }, "game").map((g) => ({
    slug: String((g.data as { slug?: string }).slug ?? ""),
    name: String((g.data as { name?: string }).name ?? ""),
  }));

  const key = ["hub", uid, team];
  const data = useQuery({
    queryKey: key,
    queryFn: async () => {
      const [led, bal, bat] = await Promise.all([H.ledger<LedgerRow>(team), H.balances<Balance>(team), H.batches<Batch>(team)]);
      return { led, bal, bat };
    },
  });
  const { led, bal, bat } = data.data ?? { led: [], bal: [], bat: [] };
  const err = data.error
    ? /function|does not exist|schema cache|404/i.test((data.error as Error).message)
      ? "The payouts tables are not installed yet. Run supabase/06_payouts.sql in Supabase → SQL Editor, then reload."
      : (data.error as Error).message
    : "";
  const refresh = async () => {
    setSel(new Set());
    await qc.refetchQueries({ queryKey: key });
  };

  const mine = bal.find((b) => b.user_id && b.user_id === uid);
  const tabs: [Tab, string][] = [["ledger", "Ledger"], ["boosters", "Boosters"], ["payouts", "Payouts"], ...(mine ? ([["mine", "My earnings"]] as [Tab, string][]) : [])];
  const cur_tab: Tab = tabs.some((t) => t[0] === tab) ? tab : "ledger";
  const owed = sumOf(bal, "owed"), pend = sumOf(bal, "pending"), paid = sumOf(bal, "paid_net"), todo = led.filter((r) => ["todo", "draft"].includes(rstate(r))).length;
  const tname = tl.find((t) => t.id === team)?.name || "";
  const rows = useMemo(() => filterLedger(led, filter, q), [led, filter, q]);

  const run = async (fn: () => Promise<unknown>, ok: string | null) => {
    try {
      await fn();
      if (ok) toast(ok);
      return true;
    } catch (e) {
      toast((e as Error).message, true);
      return false;
    }
  };
  const finalizeSel = async () => {
    const ids = [...sel].filter((id) => {
      const x = led.find((y) => y.id === id);
      return x && x.shares.length && !x.locked;
    });
    if (!ids.length) return toast("Select orders that have boosters and are not finalized yet.", true);
    if (!confirm(`Finalize ${ids.length} orders? Their amounts become payable and cannot be edited unless you re-open them.`)) return;
    let n = 0;
    const no: string[] = [];
    for (const id of ids) {
      try {
        await H.lockSplit(id, true);
        n++;
      } catch (e) {
        no.push(`${led.find((y) => y.id === id)?.code ?? "order"}: ${(e as Error).message}`);
      }
    }
    if (no.length) toast(`${n} finalized. Not finalized: ${no.join(" · ")}`, true);
    else toast(`${n} finalized`);
    await refresh();
  };
  const ready = bal.filter((b) => b.owed > 0.004);
  const pay = async () => {
    const ids = pick ? ready.filter((x) => pick.has(x.id)).map((x) => x.id) : ready.map((x) => x.id),
      tot = ready.filter((x) => ids.includes(x.id)).reduce((s, x) => s + x.owed, 0);
    if (!ids.length) return toast("Pick at least one booster.", true);
    if (!confirm(`Create a payout batch for ${ids.length} boosters, ${usd(tot)} gross?\nThis marks their finalized orders as paid.`)) return;
    store.set("gh_fx", fx);
    store.set("gh_cur", cur);
    let left = 0;
    const made = async () => {
      const r = (await H.makeBatch(team, ids, +fx, +fee || 0, note)) as { skipped?: unknown[] } | null;
      left = r?.skipped?.length ?? 0;
    };
    if (await run(made, null)) {
      toast(left ? `Payout batch created. ${left} order(s) were not paid: see “Not paid yet”.` : "Payout batch created");
      setPick(null);
      setNote("");
      setTab("payouts");
      await refresh();
      requestAnimationFrame(() => document.querySelector<HTMLDetailsElement>("details.batch")?.setAttribute("open", ""));
    }
  };

  return (
    <section className="wrap hub">
      <div className="hub-head">
        <div>
          <h1>{adm ? "Team hub" : "My team"}</h1>
          <p className="muted">{adm ? "Who worked on each order, and who gets paid." : "Your orders and your earnings."}</p>
        </div>
        <div className="hub-tools">
          {tl.length > 1 ? (
            <select
              value={team}
              aria-label="Team"
              onChange={(e) => {
                setTeam(e.target.value);
                setPick(null);
              }}
            >
              {tl.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.name}
                </option>
              ))}
            </select>
          ) : (
            <b className="hub-team">{tname}</b>
          )}
          {canOpen(routes.dashboard(), me) ? (
            <Link className={btn("ghost sm")} href={routes.dashboard()}>
              Orders board
            </Link>
          ) : null}
          {canOpen(routes.jobs(), me) ? (
            <Link className={btn("ghost sm")} href={routes.jobs()}>
              Job board
            </Link>
          ) : null}
          <button className={btn("ghost sm")} title="Reload" onClick={() => void refresh()}>
            <Icon name="clock" size={16} /> Refresh
          </button>
        </div>
      </div>
      {err ? (
        <div className="hub-err" role="alert">
          {err}
        </div>
      ) : null}
      <div className="hub-kpi">
        <div className="kt ok"><span>{adm ? "Owed to boosters now" : "Owed to you now"}</span><b>{usd(owed)}</b><small>finalized, not paid yet</small></div>
        <div className="kt"><span>Waiting for finalize</span><b>{usd(pend)}</b><small>estimated from drafts</small></div>
        <div className="kt gold"><span>Paid out (net)</span><b>{usd(paid)}</b><small>{num(sumOf(bal, "batches"))} payments</small></div>
        <div className="kt hot"><span>Orders without a final split</span><b>{todo}</b><small>{money ? "one booster? use Pay booster on the Orders desk" : lead ? "a Payouts admin finalizes them" : "report your runs on your orders"}</small></div>
      </div>
      <div className="hub-tabs">
        <div className="seg">
          {tabs.map(([k, l]) => (
            <button key={k} className={cur_tab === k ? "on" : ""} onClick={() => setTab(k)}>
              {l}
            </button>
          ))}
        </div>
      </div>
      <div id="hub-body">
        {!data.data && !err ? <p className="muted">Loading…</p> : null}
        {data.data && cur_tab === "ledger" ? (
          <Ledger
            {...{ adm, money, prices, led, rows, filter, setFilter: (f: HubFilter) => { setFilter(f); setSel(new Set()); }, q, setQ, sel, setSel, mine }}
            onImport={async () => (await openImport(team, games)) && (setFilter("todo"), await refresh())}
            onCsv={() => download(`ledger-${new Date().toISOString().slice(0, 10)}.csv`, ledgerCsv(rows))}
            onAssign={async () => (await openAssign([...sel], bal)) && (await refresh())}
            onFinalize={() => void finalizeSel()}
            onSplit={async (r) => (await openSplit(r, bal, money)) && (await refresh())}
            onJoin={async (r) => (await openJoin(r)) && (await refresh())}
          />
        ) : null}
        {data.data && cur_tab === "boosters" ? (
          <Boosters adm={adm} lead={lead} bal={bal} onForm={async (b) => (await openBoosterForm(team, b)) && (await refresh())} />
        ) : null}
        {data.data && cur_tab === "payouts" ? (
          <Payouts
            {...{ adm: money, bal, bat, ready, pick, setPick, fx, setFx, cur, setCur, fee, setFee, note, setNote }}
            held={led.filter((r) => rstate(r) === "held")}
            onPay={() => void pay()}
            onFee={async (batch, bid, v) => (await run(() => H.setLineFee(batch, bid, v), "Fee saved")) && (await refresh())}
          />
        ) : null}
        {data.data && cur_tab === "mine" ? <Mine mine={mine} led={led} bat={bat} cur={cur} /> : null}
      </div>
    </section>
  );
}

function Ledger(p: {
  adm: boolean; money: boolean; prices: boolean; led: LedgerRow[]; rows: LedgerRow[]; filter: HubFilter; setFilter: (f: HubFilter) => void; q: string;
  setQ: (s: string) => void; sel: Set<string>; setSel: (s: Set<string>) => void; mine?: Balance;
  onImport: () => void; onCsv: () => void; onAssign: () => void; onFinalize: () => void;
  onSplit: (r: LedgerRow) => void; onJoin: (r: LedgerRow) => void;
}) {
  const { adm, money, prices, led, rows, sel } = p;
  const selN = [...sel].filter((id) => led.some((r) => r.id === id)).length;
  const allOn = rows.length > 0 && rows.every((r) => sel.has(r.id));
  const toggle = (id: string) => {
    const n = new Set(sel);
    if (n.has(id)) n.delete(id);
    else n.add(id);
    p.setSel(n);
  };
  return (
    <>
      <div className="hub-bar">
        <div className="seg">
          {([["todo", "To do"], ["final", "Ready to pay"], ["paid", "Paid"], ["all", "All"]] as [HubFilter, string][]).map(([k, l]) => (
            <button key={k} className={p.filter === k ? "on" : ""} onClick={() => p.setFilter(k)}>
              {l} <i>{countFilter(led, k)}</i>
            </button>
          ))}
        </div>
        <label className="hub-search">
          <Icon name="search" size={16} />
          <input id="hub-q" type="search" placeholder="Search order, booster, service…" value={p.q} onChange={(e) => p.setQ(e.target.value)} />
        </label>
        {adm ? (
          <span className="hub-actions">
            {money ? <button className={btn("ghost sm")} onClick={p.onImport}>Import history</button> : null}
            <button className={btn("ghost sm")} onClick={p.onCsv}>Export CSV</button>
          </span>
        ) : null}
      </div>
      {money ? (
        <p className="muted tiny" data-pay-place>
          An order is paid in one place. One booster: “Pay booster” on the Orders desk. Several boosters: split it here, and it is paid
          from the Payouts tab.
        </p>
      ) : null}
      {money && selN ? (
        <div className="hub-sel">
          <b>{selN} selected</b>
          <button className={btn("primary sm")} onClick={p.onAssign}>Assign boosters</button>
          <button className={btn("ghost sm")} onClick={p.onFinalize}>Finalize</button>
          <button className={btn("ghost sm")} onClick={() => p.setSel(new Set())}>Clear</button>
        </div>
      ) : null}
      <div className="hub-table">
        <table className="lg">
          <thead>
            <tr>
              {money ? (
                <th className="c">
                  <input type="checkbox" aria-label="Select all" checked={allOn} onChange={() => p.setSel(allOn ? new Set([...sel].filter((id) => !rows.some((r) => r.id === id))) : new Set([...sel, ...rows.map((r) => r.id)]))} />
                </th>
              ) : null}
              <th>Date</th><th>Order</th>{prices ? <th className="r">Total</th> : null}<th className="r">Runs</th><th>Who worked</th>{prices ? <th className="r">House</th> : null}<th>Status</th><th />
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => {
              const s = rstate(r), [lab, cls] = STATE[s];
              const total = r.total ?? 0, pool = total * (1 - (r.house ?? 0) / 100), assigned = sumOf(r.shares, "share");
              const kept = r.split_mode === "manual" || !r.shares.length ? 0 : Math.max(pool - assigned, 0) + (total - pool);
              const joined = p.mine && r.shares.some((x) => x.booster_id === p.mine!.id);
              return (
                <tr key={r.id} data-oid={r.id}>
                  {money ? (
                    <td className="c">
                      <input type="checkbox" checked={sel.has(r.id)} aria-label={`Select ${r.code}`} onChange={() => toggle(r.id)} />
                    </td>
                  ) : null}
                  <td className="nw">{day(r.completed_at || r.created_at)}</td>
                  <td>
                    <b>{r.code}</b>
                    {r.imported ? <> <span className="badge">history</span></> : null}
                    <br />
                    <small className="muted">
                      {r.service || r.game_name || ""}
                      {r.run_type ? " · " + r.run_type : ""}
                      {r.source ? " · from " + r.source : ""}
                    </small>
                  </td>
                  {prices ? (
                    <td className="r nw">
                      {usd(r.total)}
                      {r.currency && r.currency !== "USD" ? <><br /><small className="muted">{fmt(r.orig_price)} {r.currency}</small></> : null}
                    </td>
                  ) : null}
                  <td className="r">
                    {num(r.runs)}
                    {r.seats ? <><br /><small className="muted">{r.seats} seats</small></> : null}
                  </td>
                  <td className="who">
                    {r.shares.length ? (
                      r.shares.map((x) => (
                        <span key={x.booster_id} className={`wchip ${x.paid ? "paid" : ""} ${x.full ? "full" : ""}`} title={`${x.name}: ${num(x.done)} of ${num(r.runs)} runs`}>
                          {x.name} <i>{num(x.done)}/{num(r.runs)}</i> <b>{usd(x.share)}</b>
                        </span>
                      ))
                    ) : (
                      <span className="muted">Nobody yet</span>
                    )}
                  </td>
                  {prices ? <td className="r nw">{kept > 0.004 ? <span className="muted">{usd(kept)}</span> : null}</td> : null}
                  <td>
                    <span className={`badge ${cls}`}>{lab}</span>
                    {s === "held" ? (
                      <small className="muted" data-hold style={{ display: "block", maxWidth: 240 }}>
                        {r.hold}
                      </small>
                    ) : null}
                  </td>
                  <td className="r nw">
                    {adm ? (
                      <button className={btn("ghost sm")} onClick={() => p.onSplit(r)}>{s === "paid" || !money ? "View" : r.locked ? "Open" : "Split"}</button>
                    ) : joined || r.locked ? (
                      <button className={btn("ghost sm")} onClick={() => p.onSplit(r)}>View</button>
                    ) : p.mine ? (
                      <button className={btn("primary sm")} onClick={() => p.onJoin(r)}>I worked on this</button>
                    ) : null}
                  </td>
                </tr>
              );
            })}
            {rows.length ? null : (
              <tr>
                <td colSpan={9} className="muted empty">{led.length ? "Nothing here. Try another filter." : "No completed or in-progress orders yet."}</td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
      {rows.length ? (
        <p className="muted tiny">
          {rows.length} orders · {prices ? <>total {usd(sumOf(rows, "total"))} · </> : null} {usd(rows.reduce((a, r) => a + sumOf(r.shares, "share"), 0))} assigned to boosters
        </p>
      ) : null}
    </>
  );
}

function Boosters({ adm, lead, bal, onForm }: { adm: boolean; lead: boolean; bal: Balance[]; onForm: (b: Balance | null) => void }) {
  return (
    <>
      <div className="hub-bar">
        <p className="muted" style={{ margin: 0 }}>
          {adm ? "Everyone who can earn from orders. People with an account can sign in and see their own earnings." : "Your teammates."}
        </p>
        {lead ? <button className={btn("primary sm")} onClick={() => onForm(null)}>Add booster</button> : null}
      </div>
      <div className="hub-table">
        <table className="lg">
          <thead>
            <tr><th>Booster</th><th className="r">Owed now</th><th className="r">Pending</th><th className="r">Paid (net)</th><th className="r">Runs paid</th><th>Last paid</th>{adm ? <th>Pays via</th> : null}<th /></tr>
          </thead>
          <tbody>
            {bal.map((b) => (
              <tr key={b.id} className={b.active ? "" : "is-hidden"} data-bid={b.id}>
                <td>
                  <b>{b.name}</b> {b.linked ? <span className="badge plan" title="Has an account">account</span> : null}
                  {b.active ? null : <> <span className="badge-hidden">inactive</span></>}
                  {adm && b.email ? <><br /><small className="muted">{b.email}</small></> : null}
                </td>
                <td className="r"><b>{usd(b.owed)}</b></td>
                <td className="r muted">{usd(b.pending)}</td>
                <td className="r">{usd(b.paid_net)}</td>
                <td className="r">{num(b.paid_runs)}</td>
                <td className="nw">{day(b.last_paid) || "-"}</td>
                {adm ? <td>{b.payout_method || ""}</td> : null}
                <td className="r">{lead ? <button className={btn("ghost sm")} onClick={() => onForm(b)}>Edit</button> : null}</td>
              </tr>
            ))}
            {bal.length ? null : (
              <tr><td colSpan={8} className="muted empty">No boosters yet.</td></tr>
            )}
          </tbody>
          {bal.length > 1 ? (
            <tfoot>
              <tr><td>Total</td><td className="r">{usd(sumOf(bal, "owed"))}</td><td className="r">{usd(sumOf(bal, "pending"))}</td><td className="r">{usd(sumOf(bal, "paid_net"))}</td><td className="r">{num(sumOf(bal, "paid_runs"))}</td><td />{adm ? <td /> : null}<td /></tr>
            </tfoot>
          ) : null}
        </table>
      </div>
    </>
  );
}

function Payouts(p: {
  adm: boolean; bal: Balance[]; bat: Batch[]; ready: Balance[]; held: LedgerRow[]; pick: Set<string> | null; setPick: (s: Set<string> | null) => void;
  fx: string; setFx: (s: string) => void; cur: string; setCur: (s: string) => void; fee: string; setFee: (s: string) => void;
  note: string; setNote: (s: string) => void; onPay: () => void; onFee: (batch: string, bid: string, v: number) => void;
}) {
  const { ready, fee, fx, cur } = p;
  const pct = +fee || 0, rate = +fx || 0;
  const tot = sumOf(ready, "owed");
  const picked = p.pick ?? new Set(ready.map((b) => b.id));
  const pay = ready.reduce((a, b) => a + (picked.has(b.id) ? b.owed : 0), 0);
  const net = pay - Math.round(pay * pct) / 100;
  const toggle = (id: string) => {
    const n = new Set(picked);
    if (n.has(id)) n.delete(id);
    else n.add(id);
    p.setPick(n);
  };
  return (
    <>
      {p.adm ? (
        <div className="card pay-card">
          <h2>Pay boosters</h2>
          {ready.length ? (
            <>
              <table className="lg">
                <thead><tr><th className="c" /><th>Booster</th><th className="r">Runs</th><th className="r">Owed</th><th className="r">Fee</th><th className="r">Net</th><th className="r">{cur}</th></tr></thead>
                <tbody>
                  {ready.map((b) => {
                    const f = Math.round(b.owed * pct) / 100, n = b.owed - f, on = picked.has(b.id);
                    return (
                      <tr key={b.id} className={on ? "" : "is-hidden"} data-bid={b.id}>
                        <td className="c"><input type="checkbox" checked={on} aria-label={`Pay ${b.name}`} onChange={() => toggle(b.id)} /></td>
                        <td><b>{b.name}</b>{b.payout_method ? <><br /><small className="muted">{b.payout_method}</small></> : null}</td>
                        <td className="r">{num(b.owed_runs)}</td><td className="r">{usd(b.owed)}</td><td className="r muted">{usd(f)}</td>
                        <td className="r"><b>{usd(n)}</b></td><td className="r">{fmt(n * rate)}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
              <div className="pay-form">
                <label>
                  1 USD ={" "}
                  <span className="inl">
                    <input id="pay-fx" type="number" min="0.01" step="any" value={fx} onChange={(e) => p.setFx(e.target.value)} />
                    <input id="pay-cur" value={cur} maxLength={6} aria-label="Currency" onChange={(e) => p.setCur(e.target.value || "EGP")} />
                  </span>
                </label>
                <label>
                  Fee %
                  <input id="pay-fee" type="number" min="0" max="100" step="any" value={fee} onChange={(e) => p.setFee(e.target.value)} />
                </label>
                <label className="grow">
                  Note (optional)
                  <input id="pay-note" maxLength={120} value={p.note} placeholder="e.g. week 49" onChange={(e) => p.setNote(e.target.value)} />
                </label>
              </div>
              <div className="pay-total">
                <span>
                  Paying <b>{picked.size}</b> of {ready.length} · gross {usd(pay)} · net <b>{usd(net)}</b> ≈ <b>{fmt(net * rate)} {cur}</b>
                </span>
                <button className={btn("primary")} disabled={!(pay > 0 && rate > 0)} onClick={p.onPay}>Create payout batch</button>
              </div>
              <p className="muted tiny">This marks those shares as paid and saves a receipt below. Total waiting: {usd(tot)}.</p>
            </>
          ) : (
            <p className="muted">Nothing is waiting. Finalize orders in the Ledger and they show up here.</p>
          )}
        </div>
      ) : null}
      {p.held.length ? (
        <>
          <h2 className="sec-h">Not paid yet</h2>
          <p className="muted">Finalized, but the payout rule holds these orders. They are left out of a batch.</p>
          <ul className="tr-list" data-held>
            {p.held.map((r) => (
              <li key={r.id}>
                <b>{r.code}</b> <span className="muted">{r.shares.filter((s) => !s.paid).map((s) => s.name).join(", ")}</span>
                <br />
                <small>{r.hold}</small>
              </li>
            ))}
          </ul>
        </>
      ) : null}
      <h2 className="sec-h">Payment history</h2>
      {p.bat.length ? p.bat.map((b) => <BatchView key={b.id} b={b} adm={p.adm} cur={cur} onFee={p.onFee} />) : <p className="muted">No payments yet.</p>}
    </>
  );
}

function BatchView({ b, adm, cur, onFee }: { b: Batch; adm: boolean; cur: string; onFee: (batch: string, bid: string, v: number) => void }) {
  const net = sumOf(b.lines, "net"), gross = sumOf(b.lines, "gross"), fee = sumOf(b.lines, "fee");
  const copy = async () => {
    const t = batchText(b, cur);
    try {
      await navigator.clipboard.writeText(t);
      toast("Copied. Paste it in Discord.");
    } catch {
      prompt("Copy this:", t);
    }
  };
  return (
    <details className="batch" data-batch={b.id}>
      <summary>
        <b>{b.code}</b><span>{day(b.created_at)}</span><span>{usd(net)} net</span>
        <span className="muted">{b.lines.length} {b.lines.length === 1 ? "person" : "people"}{b.note ? " · " + b.note : ""}</span>
      </summary>
      <div className="hub-table">
        <table className="lg">
          <thead><tr><th>Booster</th><th className="r">Orders</th><th className="r">Runs</th><th className="r">Gross</th><th className="r">Fee</th><th className="r">Net</th><th className="r">{cur} @ {num(b.fx_rate)}</th></tr></thead>
          <tbody>
            {b.lines.map((l) => (
              <tr key={l.booster_id} data-bid={l.booster_id}>
                <td>{l.name}</td><td className="r">{l.orders}</td><td className="r">{num(l.runs)}</td><td className="r">{usd(l.gross)}</td>
                <td className="r">
                  {adm ? (
                    <input className="fee-in" type="number" min="0" step="any" defaultValue={(+l.fee).toFixed(2)} aria-label={`Fee for ${l.name}`} onBlur={(e) => +e.target.value !== +l.fee && onFee(b.id, l.booster_id, +e.target.value)} />
                  ) : (
                    usd(l.fee)
                  )}
                </td>
                <td className="r"><b>{usd(l.net)}</b></td><td className="r">{fmt(l.local)}</td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr><td>Total</td><td /><td className="r">{num(sumOf(b.lines, "runs"))}</td><td className="r">{usd(gross)}</td><td className="r">{usd(fee)}</td><td className="r">{usd(net)}</td><td className="r">{fmt(sumOf(b.lines, "local"))}</td></tr></tfoot>
        </table>
      </div>
      <div className="hub-actions"><button className={btn("ghost sm")} onClick={() => void copy()}>Copy for Discord</button></div>
    </details>
  );
}

function Mine({ mine, led, bat, cur }: { mine?: Balance; led: LedgerRow[]; bat: Batch[]; cur: string }) {
  if (!mine) return <p className="muted">Your account is not linked to a booster yet. Ask a team owner to add your email.</p>;
  const rows = led.map((r) => ({ r, s: r.shares.find((s) => s.booster_id === mine.id) })).filter((x): x is { r: LedgerRow; s: NonNullable<typeof x.s> } => !!x.s);
  const lines = bat.flatMap((b) => b.lines.filter((l) => l.booster_id === mine.id).map((l) => ({ b, l })));
  return (
    <>
      <div className="hub-kpi">
        <div className="kt ok"><span>Owed to you</span><b>{usd(mine.owed)}</b><small>{num(mine.owed_runs)} runs finalized</small></div>
        <div className="kt"><span>Pending</span><b>{usd(mine.pending)}</b><small>waiting for the owner to finalize</small></div>
        <div className="kt gold"><span>Paid so far</span><b>{usd(mine.paid_net)}</b><small>{num(mine.paid_runs)} runs · {num(mine.batches)} payments</small></div>
        <div className="kt"><span>Average per run</span><b>{usd(mine.paid_runs ? mine.paid_gross / mine.paid_runs : 0)}</b><small>gross, paid runs</small></div>
      </div>
      <h2 className="sec-h">Your work</h2>
      <div className="hub-table">
        <table className="lg">
          <thead><tr><th>Date</th><th>Order</th><th className="r">Runs done</th><th className="r">Your share</th><th>Status</th></tr></thead>
          <tbody>
            {rows.map(({ r, s }) => (
              <tr key={r.id}>
                <td className="nw">{day(r.completed_at || r.created_at)}</td>
                <td><b>{r.code}</b><br /><small className="muted">{r.service || ""}</small></td>
                <td className="r">{num(s.done)} / {num(r.runs)}</td>
                <td className="r"><b>{usd(s.share)}</b></td>
                <td><span className={`badge ${s.paid ? "p-paid" : r.locked ? "plan" : "s-in_progress"}`}>{s.paid ? "Paid " + day(s.paid_at) : r.locked ? "Ready to pay" : "Draft"}</span></td>
              </tr>
            ))}
            {rows.length ? null : <tr><td colSpan={5} className="muted empty">No work recorded yet. Use “I worked on this” in the Ledger.</td></tr>}
          </tbody>
        </table>
      </div>
      <h2 className="sec-h">Payments to you</h2>
      {lines.length ? lines.map(({ b, l }) => (
        <div className="pay-row" key={b.id}><b>{b.code}</b><span>{day(b.created_at)}</span><span>{usd(l.net)}</span><span className="muted">{fmt(l.local)} {cur}</span></div>
      )) : <p className="muted">No payments yet.</p>}
    </>
  );
}
