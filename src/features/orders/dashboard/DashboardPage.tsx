"use client";
import Link from "next/link";
import { useMemo, useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { supabase } from "@/lib/supabase/client";
import { loadEvents, loadMembers } from "@/lib/supabase/table-reads";
import {
  adminArchive,
  adminAssign,
  adminCancel,
  adminMarkPaid,
  adminReopen,
  adminUnarchive,
  closeoutStates,
  ORDER_STAGES,
  orderViews,
  releaseJob,
  routeOrder,
  setJobHold,
  startJob,
  type CloseoutState,
} from "@/lib/supabase/rpc/orders";
import { can, useAuth } from "@/features/auth/store";
import { useCtx } from "@/features/auth/use-ctx";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { useStore } from "@/features/catalog/use-store";
import { RoleGate } from "@/features/auth/RoleGate";
import { ToJobs } from "@/features/auth/ToJobs";
import { useMe } from "@/features/auth/use-me";
import { canOpen, firstQueue, has, isPlatformAdmin, onlyLeads, queuesOf, seesMoney, takesJobs, type Queue } from "@/lib/access";
import { withOwnReason } from "@/features/orders/own-reason";
import { runAdminAction } from "@/features/admin/actions";
import { saveOrderNotes } from "@/features/admin/admin-writes";
import { PAY, STATUS } from "../types";
import { applyFilters, DASH0, inQueue, kpisOf, QUEUE, statsOf, toCSV, type DashUi, type Order } from "./lib";
import { TeamDesk } from "./TeamDesk";
import { actsOf, OrderList, OrderTable, type OrderAct } from "./OrderList";
import { STAFF_STAGE } from "../StageBadge";
import { guard, orderKeys, ordersQuery, POLL, pollEvery, useOrderAction, useOrderRefresh } from "../api";
import { openOrderDetail } from "./OrderDetail";
import { openCloseout, openSendProof } from "./Closeout";
import { money } from "@/features/pricing/lib/money";
import { ConfirmWaiting } from "./ConfirmWaiting";
import { routes } from "@/lib/routes";
import { requestRelease } from "@/lib/supabase/rpc/jobs";

type Member = { user_id: string; team_id: string; display_name: string; role: string };

/** The staff order dashboard, "Booster console" (legacy app.paintDashboard + console.js). Refreshes every 45 s. */
export function DashboardPage() {
  const me = useMe();
  if (!canOpen(routes.dashboard(), me) && takesJobs(me) && !me.mfaPending) return <ToJobs />;
  return (
    <RoleGate path={routes.dashboard()} title="Orders desk">
      {/* 48: a team leader reads their own team's list; order rows are for the order permissions */}
      {onlyLeads(me) ? <TeamDesk /> : <Dashboard />}
    </RoleGate>
  );
}

function Dashboard() {
  const ctx = useCtx();
  const auth = useAuth();
  const store = useStore().data;
  const uid = auth.session?.user.id ?? "";
  const [ui, setUi] = useState<DashUi>(DASH0);
  const queues = queuesOf(ctx.me);
  const [queue, setQueue] = useState<Queue | "">(() => firstQueue(ctx.me));
  const [confirming, setConfirming] = useState(false);
  const orders = useQuery(ordersQuery(uid));
  // admin check and booster payout state per order (20_closeout.sql). Empty until that SQL is run.
  const proofQ = useQuery({
    queryKey: orderKeys.closeout(uid),
    queryFn: () => closeoutStates().catch(() => [] as CloseoutState[]),
    refetchInterval: pollEvery(POLL.slow),
  });
  const proof = useMemo(() => Object.fromEntries((proofQ.data ?? []).map((r) => [r.order_id, r])), [proofQ.data]);
  // the buttons of each order, decided by the database for this person (26_order_stage.sql)
  const actsQ = useQuery({
    queryKey: [...orderKeys.actions(uid), orders.dataUpdatedAt],
    queryFn: () => orderViews((orders.data ?? []).map((o) => o.id)),
    enabled: orders.isSuccess,
    placeholderData: keepPreviousData,
    retry: false,
  });
  const acts = useMemo(() => Object.fromEntries((actsQ.data ?? []).map((r) => [r.id, r])), [actsQ.data]);
  const mem = useQuery({
    queryKey: orderKeys.members(uid),
    queryFn: () => loadMembers(supabase()) as Promise<Member[]>,
  });
  const list = useMemo(() => orders.data ?? [], [orders.data]),
    members = useMemo(() => mem.data ?? [], [mem.data]);
  const teams = store?.teams ?? [];
  const games = rowsOf({ items: store?.catalog.items ?? [] }, "game");
  // one shared way to refresh after an action and to report a failure (features/orders/api.ts)
  const refresh = useOrderRefresh(uid);
  const act = useOrderAction(uid);
  // The admin buttons need a written reason / note (it goes into the order history). Cancelling the prompt stops the action.
  const ask = (q: string) => {
    const v = window.prompt(q);
    if (v === null) throw new Error("Cancelled. Nothing was changed.");
    if (v.trim().length < 3) throw new Error("Please write a few words. It is saved in the order history.");
    return v.trim();
  };
  const markPaid = (o: Order) =>
    adminMarkPaid(o.id, ask(`How was order ${o.code} paid? (for example: bank transfer, cash)`));

  const onPass = (o: Order, teamId: string) =>
    guard(async () => {
      await routeOrder(o.id, "pass", teamId);
      await refresh();
      toast(`Passed to ${teams.find((t) => t.id === teamId)?.name || "the team"}. They will see it in their Orders.`);
    });
  const c = { proof, acts: actsQ.isSuccess ? acts : undefined };
  const onAct = async (a: OrderAct, o: Order) => {
    // proof and admin check (20_closeout.sql): "complete" now means "send proof screenshots"; only an admin completes
    if (a === "complete")
      return guard(async () => {
        if (await openSendProof(o)) await refresh();
      });
    if (a === "closeout")
      return guard(async () => {
        if (await openCloseout({ ...o, split: !!acts[o.id]?.payout_wait?.includes("Team hub") })) await refresh();
      });
    // job buttons go through the database's job functions (18_lockdown.sql)
    const jobs: Partial<Record<OrderAct, () => Promise<unknown> | false>> = {
      // 46: with the Orders permission, taking a free job for yourself is an assignment (only the owner may, with a reason)
      start: async () => {
        if (!o.assigned_to && can(auth, "orders")) await withOwnReason((why) => adminAssign(o.id, uid, why));
        await startJob(o.id);
      },
      resume: () => setJobHold(o.id, "in_progress"),
      release: () => confirm(`Give order ${o.code} back so another booster can take it?`) && releaseJob(o.id),
      // after the start an admin decides (27_job_board.sql)
      request_release: () => {
        const why = window.prompt(`Why do you need to give order ${o.code} back? An admin reads this before deciding.`);
        return why !== null && requestRelease(o.id, why);
      },
    };
    const job = jobs[a];
    if (job)
      return act(
        job,
        {
          start: "You took this job. Good luck!",
          resume: "In progress again.",
          release: "Job released.",
          request_release: "Request sent. An admin will answer soon.",
        }[a as "start"],
      );
    const routes: Partial<Record<OrderAct, () => Promise<unknown> | false>> = {
      take: () => routeOrder(o.id, "take"),
      accept: () => routeOrder(o.id, "accept"),
      decline: () => confirm(`Pass order ${o.code} back to the owner?`) && routeOrder(o.id, "decline"),
    };
    const route = routes[a];
    if (route)
      return act(
        route,
        {
          take: "You took this order. The work starts when it is paid and has a booster.",
          accept: "Order accepted. The work starts when it is paid and has a booster.",
          decline: "Passed back to the owner.",
        }[a as "take"],
      );
    if (a === "details") {
      let events: Array<{ at: string }> = [];
      try {
        events = (await loadEvents(supabase(), o.id)) as typeof events;
      } catch {}
      await openOrderDetail(o, events as never, members, {
        stage: acts[o.id]?.stage ?? o.stage,
        actions: actsOf(c, o.id),
        refund: acts[o.id]?.refund,
        me: uid,
        teams,
        onChanged: refresh,
        onSave: async (ord, patch) => {
          const { __team, ...p } = patch as Record<string, unknown> & { __team?: string };
          if (__team !== undefined)
            await routeOrder(
              ord.id,
              __team === "" ? "unassign" : __team === auth.team?.id ? "take" : "pass",
              __team || null,
            );
          // each change goes through its own checked database function; the order matters (pay-first: paid, then assigned, then started)
          if (p.payment_status !== undefined) {
            if (p.payment_status !== "paid") throw new Error("Payment can only be marked paid here.");
            await markPaid(ord);
          }
          if (p.assigned_to !== undefined && p.status !== "in_progress")
            await withOwnReason((why) => adminAssign(ord.id, (p.assigned_to as string | null) || null, why));
          if (p.status !== undefined) {
            if (p.status === "cancelled") await adminCancel(ord.id, ask(`Why is order ${ord.code} cancelled?`));
            else if (p.status === "in_progress" && ord.status === "pending") {
              if (p.assigned_to && (p.assigned_to !== uid || can(auth, "orders"))) 
                await withOwnReason((why) => adminAssign(ord.id, p.assigned_to as string, why));
              await startJob(ord.id);
            } else if (p.status === "pending" || p.status === "in_progress")
              await adminReopen(
                ord.id,
                ask(
                  `Why is order ${ord.code} going back to ${p.status === "pending" ? "new requests" : "in progress"}?`,
                ),
                p.status,
              );
            else throw new Error("That status can't be set here.");
          }
          if (p.staff_notes !== undefined) await saveOrderNotes(ord.id, String(p.staff_notes));
          await refresh();
          toast("Saved");
        },
      });
      return;
    }
    // admin buttons: every one is a checked database function (supabase/23, 25). Nothing writes the order row directly.
    const admin: Record<string, () => Promise<unknown> | false> = {
      // the server picks: back to in progress if somebody is assigned, otherwise back to new requests
      reopen: () => adminReopen(o.id, ask(`Why is order ${o.code} being reopened?`)),
      paid: () => markPaid(o),
      archive: () => adminArchive(o.id),
      unarchive: () => adminUnarchive(o.id),
      cancel: () => confirm(`Cancel order ${o.code}?`) && adminCancel(o.id, ask(`Why is order ${o.code} cancelled?`)),
    };
    const run = admin[a];
    if (!run) return;
    await act(run, "Updated");
  };

  // filter by the stage the database sent with the buttons (fresher than the list's own copy)
  const fresh = useMemo(
    () => list.map((o) => (acts[o.id]?.stage ? { ...o, stage: acts[o.id]!.stage as string } : o)),
    [list, acts],
  );
  const rows = useMemo(
    () => applyFilters(queue ? fresh.filter((o) => inQueue(queue, o, acts[o.id])) : fresh, ui),
    [fresh, queue, ui, acts],
  );
  // how many orders are in each stage (the stage filter shows it), and the applicants waiting (27_job_board.sql)
  const stageCount = useMemo(() => {
    const n: Partial<Record<string, number>> = {};
    for (const o of list) {
      const s = acts[o.id]?.stage ?? o.stage;
      if (s && !o.archived) n[s] = (n[s] ?? 0) + 1;
    }
    return n;
  }, [list, acts]);
  const applicantsTotal = useMemo(() => Object.values(acts).reduce((t, a) => t + (a.applicants ?? 0), 0), [acts]);
  const k = kpisOf(list);
  const set = (p: Partial<DashUi>) => setUi((u) => ({ ...u, ...p }));
  const tile = (v: React.ReactNode, l: string, cls: string) => (
    <div className={`kpi ${cls}`}>
      <b>{v}</b>
      <span>{l}</span>
    </div>
  );
  return (
    <div className="wrap dash">
      <div className="dash-head">
        <div>
          <h1>Booster console</h1>
          <p className="muted">New requests, work in progress and payments in one place.</p>
        </div>
        <div className="dash-actions">
          {can(auth, "orders") ? (
            <button className={btn("ghost sm")} data-act="confirm-many" onClick={() => setConfirming(true)}>
              Confirm for buyers
            </button>
          ) : null}
          {has(ctx.me, "payouts") ? (
            <Link className={btn("ghost sm")} data-act="payment-list" href={routes.trust("payouts")}>
              Payment list
            </Link>
          ) : null}
          {has(ctx.me, "teams") ? (
            <button className={btn("ghost sm")} data-act="teams" onClick={() => void runAdminAction("teams")}>
              Teams
            </button>
          ) : null}
          {isPlatformAdmin(ctx.me) ? (
            <button className={btn("ghost sm")} data-act="team" onClick={() => void runAdminAction("team")}>
              Discord &amp; members
            </button>
          ) : null}
          {has(ctx.me, "orders", "payments") ? (
              <button
                className={btn("ghost sm")}
                data-oact="csv"
                onClick={() => {
                  const blob = new Blob(["﻿" + toCSV(rows, teams)], { type: "text/csv" }),
                    u = URL.createObjectURL(blob),
                    l = document.createElement("a");
                  l.href = u;
                  l.download = `orders-${new Date().toISOString().slice(0, 10)}.csv`;
                  l.click();
                  URL.revokeObjectURL(u);
                }}
              >
                Export CSV
              </button>
          ) : null}
          <div className="seg" role="tablist" aria-label="Layout">
            {(["list", "table"] as const).map((v) => (
              <button
                key={v}
                role="tab"
                data-dlayout={v}
                className={(ui.layout === "table" ? "table" : "list") === v ? "on" : ""}
                aria-selected={(ui.layout === "table" ? "table" : "list") === v}
                onClick={() => set({ layout: v })}
              >
                {v === "list" ? "List" : "Table"}
              </button>
            ))}
          </div>
          <button
            className={btn("ghost sm")}
            data-oact="refresh"
            onClick={async () => {
              await refresh();
              toast("Updated");
            }}
          >
            Refresh
          </button>
        </div>
      </div>
      {confirming ? <ConfirmWaiting onClose={() => setConfirming(false)} onDone={refresh} /> : null}
      <div id="dash-kpi" className="kpis">
        {tile(k.pending, "New requests", "k-new")}
        {tile(k.working, "In progress", "k-work")}
        {tile(k.waiting, "Waiting for client", "k-wait")}
        {seesMoney(ctx.me) ? (
          <>
            {tile(money(k.due), "To collect", "k-due")}
            {tile(money(k.paid), "Collected", "k-paid")}
          </>
        ) : null}
      </div>
      {queues.length ? (
        <div className="seg" role="group" aria-label="Work to do" id="dash-queues">
          <button type="button" className={queue ? "" : "on"} aria-pressed={!queue} data-queue="" onClick={() => setQueue("")}>
            All orders
          </button>
          {queues.map((q) => (
            <button
              key={q}
              type="button"
              className={queue === q ? "on" : ""}
              aria-pressed={queue === q}
              data-queue={q}
              onClick={() => setQueue(q)}
            >
              {QUEUE[q]} ({fresh.filter((o) => inQueue(q, o, acts[o.id])).length})
            </button>
          ))}
        </div>
      ) : null}
      <div id="dash-stats" className="dash-stats">
        {statsOf(list, has(ctx.me, "orders", "routing")).map((s) => (
          <button
            key={s.label}
            className={`chip-stat ${s.cls}`}
            data-dstat
            data-status={s.status}
            data-pay={s.pay}
            data-team={s.team}
            onClick={() => {
              setQueue("");
              set({ status: s.status, pay: s.pay, team: s.team, view: "active" });
            }}
          >
            <b>{s.n}</b>
            <span>{s.label}</span>
          </button>
        ))}
      </div>
      <div className="dash-filters">
        <div className="seg" role="tablist">
          {(
            [
              ["active", "Active"],
              ["archive", "Archive"],
              ["all", "All"],
            ] as const
          ).map(([v, l]) => (
            <button
              key={v}
              role="tab"
              data-dview={v}
              className={ui.view === v ? "on" : ""}
              aria-selected={ui.view === v}
              onClick={() => set({ view: v })}
            >
              {l}
            </button>
          ))}
        </div>
        <input
          id="dash-q"
          type="search"
          placeholder="Search code, name, Discord, service…"
          value={ui.q}
          aria-label="Search orders"
          onChange={(e) => set({ q: e.target.value })}
        />
        <select
          id="dash-status"
          aria-label="Status"
          value={ui.status}
          onChange={(e) => set({ status: e.target.value })}
        >
          <option value="">All statuses</option>
          {Object.entries(STATUS).map(([k2, v]) => (
            <option key={k2} value={k2}>
              {v}
            </option>
          ))}
        </select>
        <select id="dash-stage" aria-label="Stage" value={ui.stage} onChange={(e) => set({ stage: e.target.value })}>
          <option value="">Any stage</option>
          {ORDER_STAGES.map((k2) => (
            <option key={k2} value={k2}>
              {STAFF_STAGE[k2]}
              {stageCount[k2]
                ? ` (${stageCount[k2]}${k2 === "applied" && applicantsTotal ? ` · ${applicantsTotal} applicants` : ""})`
                : ""}
            </option>
          ))}
        </select>
        <select id="dash-pay" aria-label="Payment" value={ui.pay} onChange={(e) => set({ pay: e.target.value })}>
          <option value="">Any payment</option>
          {Object.entries(PAY).map(([k2, v]) => (
            <option key={k2} value={k2}>
              {v}
            </option>
          ))}
        </select>
        <select id="dash-game" aria-label="Game" value={ui.game} onChange={(e) => set({ game: e.target.value })}>
          <option value="">All games</option>
          {games.map((g) => (
            <option key={g.id} value={g.data.slug}>
              {g.data.name}
            </option>
          ))}
        </select>
      </div>
      {actsQ.isError ? (
        <p className="notice" role="status">
          The order buttons need the latest database update: run supabase/26_order_stage.sql in Supabase → SQL Editor,
          then press Refresh. Details still open.
        </p>
      ) : null}
      <div id="dash-list">
        {ui.layout === "table" ? (
          <OrderTable orders={rows} ctx={c} me={uid} teams={teams} onAct={onAct} onPass={onPass} />
        ) : (
          <OrderList orders={rows} ctx={c} me={uid} teams={teams} onAct={onAct} onPass={onPass} />
        )}
      </div>
    </div>
  );
}
