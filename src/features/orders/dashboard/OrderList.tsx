"use client";
import { btn } from "@/components/ui/Button";
import type { CloseoutState } from "@/lib/supabase/rpc/orders";
import { money } from "@/features/pricing/lib/money";
import { ago, fmt, PAY, STATUS } from "../types";
import { itemsOf, type Order } from "./lib";

// Order cards for the staff (legacy console.renderOrderList / renderBoard). Buttons only show what the person may do;
// the database (row rules, route_order) decides again on every action.
// lead = teams where I'm owner/admin; boss = platform admin or Orders/Payments permission. Everyone else on a team is a
// plain booster: they only get the job buttons (18_lockdown.sql enforces the same in the database).
// closer = may tick "Checked" (completes orders), payer = may tick "Payment sent", proof = closeout state per order id
// (20_closeout.sql: only an admin completes an order, after checking the booster's proof screenshots).
export type Ctx = {
  admin: boolean;
  myTeams: string[];
  host: string | null;
  lead?: string[];
  boss?: boolean;
  closer?: boolean;
  payer?: boolean;
  proof?: Record<string, CloseoutState>;
};
/** Team leader (or admin) for this order? Plain boosters get the job buttons only. */
export const isLead = (ctx: Ctx, o: Pick<Order, "team_id" | "fulfil_team">) =>
  !!(ctx.boss || ctx.lead === undefined || [o.team_id, o.fulfil_team].some((t) => !!t && ctx.lead!.includes(t)));
type Team = { id: string; name: string; is_host?: boolean | null };
export type OrderAct =
  | "take"
  | "accept"
  | "decline"
  | "start"
  | "complete"
  | "closeout"
  | "release"
  | "reopen"
  | "paid"
  | "archive"
  | "unarchive"
  | "cancel"
  | "details";
const totalOf = (o: Order) => money(+(+o.total).toFixed(2));

function Acts({
  o,
  ctx,
  me,
  teams,
  onAct,
  onPass,
}: {
  o: Order;
  ctx: Ctx;
  me: string;
  teams: Team[];
  onAct: (a: OrderAct, o: Order) => void;
  onPass: (o: Order, teamId: string) => void;
}) {
  const mineT = (id?: string | null) => !!id && ctx.myTeams.includes(id),
    live = o.status === "pending" || o.status === "in_progress";
  const canWork = ctx.admin || mineT(ctx.host) || mineT(o.fulfil_team),
    waiting = !o.fulfil_team && mineT(o.requested_team);
  const canAccept = waiting && !ctx.admin,
    canDecline = !ctx.admin && (waiting || (mineT(o.fulfil_team) && o.status === "pending"));
  const lead = isLead(ctx, o),
    mineJob = o.assigned_to === me,
    // pay-first: nobody can start an unpaid pay-first order (the database refuses it too)
    awaitsPay = o.payment_plan === "upfront" && o.payment_status !== "paid",
    canStart = canWork && o.status === "pending" && !awaitsPay && (lead || !o.assigned_to || mineJob),
    canFinish = canWork && o.status === "in_progress" && (lead || mineJob);
  const pr = ctx.proof?.[o.id],
    st = pr?.work_state ?? "none",
    needsCheck = !!ctx.closer && st === "submitted" && o.status === "in_progress",
    needsPay = !!ctx.payer && !!pr?.checked && !pr.payout_sent;
  const b = (act: OrderAct, label: string, cls = "") => (
    <button key={act} className={btn("sm " + cls)} data-oact={act} onClick={() => onAct(act, o)}>
      {label}
    </button>
  );
  return (
    <div className="ord-acts">
      {canAccept ? b("accept", "Accept order", "primary") : null}
      {canStart ? b("start", "Start work", "primary") : null}
      {canFinish && st !== "submitted" && st !== "checked" ? b("complete", "Send proof", "primary") : null}
      {canFinish && st === "submitted" && !needsCheck ? b("complete", "Add more proof", "ghost") : null}
      {needsCheck ? b("closeout", "Check proof", "primary") : null}
      {needsPay ? b("closeout", "Pay booster", "primary") : null}
      {!needsCheck && !needsPay && pr && (ctx.closer || ctx.payer || lead || mineJob)
        ? b("closeout", "Proof & payment", "ghost")
        : null}
      {!lead && mineJob && live ? b("release", "Release job", "ghost") : null}
      {canWork && lead && (o.status === "completed" || o.status === "cancelled") && !(pr?.checked && !ctx.closer)
        ? b("reopen", "Reopen", "ghost")
        : null}
      {ctx.admin && live && o.fulfil_team !== ctx.host ? b("take", "Take it", "ghost") : null}
      {ctx.admin && live ? (
        <select
          className="pass-sel"
          data-pass
          aria-label="Pass to a team"
          value=""
          onChange={(e) => e.target.value && onPass(o, e.target.value)}
        >
          <option value="">Pass to team…</option>
          {teams
            .filter((t) => !t.is_host && t.id !== o.fulfil_team)
            .map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
        </select>
      ) : null}
      {canDecline ? b("decline", "Pass back to the owner", "ghost danger-b") : null}
      {(ctx.admin || (canWork && lead)) && o.payment_status !== "paid" && o.status !== "cancelled"
        ? b("paid", "Mark paid", "ghost")
        : null}
      {ctx.admin && !o.archived && (o.status === "completed" || o.status === "cancelled")
        ? b("archive", "Archive", "ghost")
        : null}
      {ctx.admin && o.archived ? b("unarchive", "Restore", "ghost") : null}
      {ctx.admin && (o.status === "pending" || o.status === "in_progress")
        ? b("cancel", "Cancel", "ghost danger-b")
        : null}
      {b("details", "Details", "ghost")}
    </div>
  );
}

/** Where the admin check and the booster payout stand (20_closeout.sql). */
export function ProofBadge({ s }: { s?: CloseoutState }) {
  if (!s || s.work_state === "none") return null;
  if (s.payout_sent) return <span className="badge p-paid">Booster paid</span>;
  if (s.checked) return <span className="badge plan">Checked · booster payout due</span>;
  if (s.work_state === "sent_back") return <span className="badge plan">Proof sent back</span>;
  return <span className="badge plan">Proof sent · needs admin check</span>;
}

const Item = ({ i }: { i: { title: string; qty: number; price?: number | null } }) => (
  <>
    {i.title} ×{i.qty}{" "}
    {i.price != null ? (
      <span className="muted">{money(+(i.price * i.qty).toFixed(2))}</span>
    ) : (
      <span className="muted">quote</span>
    )}
  </>
);

export function OrderList({
  orders,
  ctx,
  me,
  teams,
  onAct,
  onPass,
  compact = false,
}: {
  orders: Order[];
  ctx: Ctx;
  me: string;
  teams: Team[];
  onAct: (a: OrderAct, o: Order) => void;
  onPass: (o: Order, teamId: string) => void;
  compact?: boolean;
}) {
  if (!orders.length)
    return (
      <div className="empty">
        <h3>No orders here</h3>
        <p>Orders placed on the website show up here, and in your Discord channel.</p>
      </div>
    );
  const tn = (id?: string | null) => teams.find((t) => t.id === id)?.name || "a team";
  return (
    <>
      {orders.map((o) => {
        const items = itemsOf(o),
          mine = !!o.assigned_to && o.assigned_to === me,
          acts = <Acts o={o} ctx={ctx} me={me} teams={teams} onAct={onAct} onPass={onPass} />;
        if (compact)
          return (
            <article key={o.id} className={`kcard st-${o.status}`} data-oid={o.id}>
              <header>
                <b className="code">{o.code}</b>
                <span className="muted when" title={fmt(o.created_at)}>
                  {ago(o.created_at)}
                </span>
              </header>
              <p className="who">
                <b>{o.customer_name}</b>
                {o.discord ? <span className="muted"> · {o.discord}</span> : null}
              </p>
              <p className="muted">
                {o.game_name || "Custom request"}
                {o.category ? ` · ${o.category}` : ""}
              </p>
              {items.length ? (
                <ul className="ord-items">
                  {items.slice(0, 3).map((i, n) => (
                    <li key={n}>
                      <Item i={i} />
                    </li>
                  ))}
                  {items.length > 3 ? <li className="muted">+{items.length - 3} more</li> : null}
                </ul>
              ) : null}
              <p className="kfoot">
                <b>{items.length ? totalOf(o) : "Quote"}</b>
                <ProofBadge s={ctx.proof?.[o.id]} />
                <span className={`badge p-${o.payment_status}`}>{PAY[o.payment_status as keyof typeof PAY]}</span>
                {o.status === "pending" && o.payment_plan === "upfront" && o.payment_status !== "paid" ? (
                  <span className="badge plan">Waiting for payment</span>
                ) : null}
                {o.client_confirmed_at ? <span className="badge p-paid">Client confirmed</span> : null}
                {o.assigned_name ? <span className="badge team">{o.assigned_name}</span> : null}
              </p>
              {acts}
            </article>
          );
        return (
          <article key={o.id} className={`ord st-${o.status} ${o.archived ? "arch" : ""}`} data-oid={o.id}>
            <header>
              <b className="code">{o.code}</b>
              <span className={`badge s-${o.status}`}>{STATUS[o.status as keyof typeof STATUS]}</span>
              <span className={`badge p-${o.payment_status}`}>{PAY[o.payment_status as keyof typeof PAY]}</span>
              {o.fulfil_team ? (
                <span className="badge team">Team: {tn(o.fulfil_team)}</span>
              ) : o.requested_team ? (
                <span className="badge plan">Client chose {tn(o.requested_team)} · waiting</span>
              ) : (
                <span className="badge plan">No team chosen</span>
              )}
              {o.status === "pending" && o.payment_plan === "upfront" && o.payment_status !== "paid" ? (
                <span className="badge plan">Waiting for payment</span>
              ) : null}
              {o.client_confirmed_at ? (
                <span className="badge p-paid">Client confirmed</span>
              ) : o.status === "completed" ? (
                <span className="badge plan">Waiting for client</span>
              ) : null}
              <ProofBadge s={ctx.proof?.[o.id]} />
              {o.archived ? <span className="badge">Archived</span> : null}
              <span className="muted when" title={fmt(o.created_at)}>
                {ago(o.created_at)}
              </span>
            </header>
            <div className="ord-body">
              <div>
                <p className="who">
                  <b>{o.customer_name}</b>
                  {o.discord ? (
                    <>
                      {" "}
                      · Discord: <b>{o.discord}</b>
                    </>
                  ) : null}
                  {o.email ? ` · ${o.email}` : ""}
                </p>
                <p className="muted">
                  {o.game_name || "Custom request"}
                  {o.category ? ` · ${o.category}` : ""} · {items.length ? totalOf(o) : "to be quoted"}
                  {o.assigned_name ? (
                    <>
                      {" "}
                      · Assigned to <b>{o.assigned_name}</b>
                      {mine ? " (you)" : ""}
                    </>
                  ) : (
                    " · Unassigned"
                  )}
                </p>
                {items.length ? (
                  <ul className="ord-items">
                    {items.map((i, n) => (
                      <li key={n}>
                        <Item i={i} />
                      </li>
                    ))}
                  </ul>
                ) : null}
                {o.notes ? <p className="ord-notes">{o.notes}</p> : null}
              </div>
              {acts}
            </div>
          </article>
        );
      })}
    </>
  );
}

export function Board(props: Omit<React.ComponentProps<typeof OrderList>, "compact">) {
  const { orders } = props;
  const done = (o: Order) => o.status === "completed";
  const col = (title: string, cls: string, rows: Order[], hint: string) => (
    <section className={`bcol ${cls}`}>
      <h3>
        {title} <i>{rows.length}</i>
      </h3>
      <div className="bcards">
        {rows.length ? <OrderList {...props} orders={rows} compact /> : <p className="muted bempty">{hint}</p>}
      </div>
    </section>
  );
  return (
    <div className="board">
      {col(
        "New requests",
        "c-new",
        orders.filter((o) => o.status === "pending"),
        "Nothing waiting.",
      )}
      {col(
        "In progress",
        "c-work",
        orders.filter((o) => o.status === "in_progress"),
        "No active jobs.",
      )}
      {col(
        "Done, needs action",
        "c-wait",
        orders.filter((o) => done(o) && (!o.client_confirmed_at || o.payment_status === "unpaid")),
        "All caught up.",
      )}
      {col(
        "Closed",
        "c-done",
        orders.filter(
          (o) => (done(o) && o.client_confirmed_at && o.payment_status !== "unpaid") || o.status === "cancelled",
        ),
        "No closed orders in this view.",
      )}
    </div>
  );
}
