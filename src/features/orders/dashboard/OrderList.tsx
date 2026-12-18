"use client";
import { btn } from "@/components/ui/Button";
import type { CloseoutState, OrderStage, StaffAction } from "@/lib/supabase/rpc/orders";
import { StageBadge } from "../StageBadge";
import { money } from "@/features/pricing/lib/money";
import { ago, fmt, PAY, STATUS } from "../types";
import { itemsOf, type Order } from "./lib";

// Order cards for the staff (legacy console.renderOrderList / renderBoard). The buttons come from the database:
// order_views (26_order_stage.sql) lists, per order, the actions the signed-in person can do right now (each one only when
// its function would accept the call). The UI only draws them; every action is checked again by its function.
// proof = closeout state per order id (20_closeout.sql), for the proof badge.
export type Ctx = {
  admin: boolean;
  myTeams: string[];
  host: string | null;
  proof?: Record<string, CloseoutState>;
  /** order id → actions. undefined while loading; an order missing from it gets no buttons but Details. */
  acts?: Record<
    string,
    {
      stage: OrderStage | null;
      actions: StaffAction[];
      applicants?: number | null;
      release_requested?: boolean;
      confirm_due?: string | null;
      payout_wait?: string | null;
    }
  >;
};
type Team = { id: string; name: string; is_host?: boolean | null };
export type OrderAct =
  | "take"
  | "accept"
  | "decline"
  | "start"
  | "complete"
  | "closeout"
  | "release"
  | "request_release"
  | "reopen"
  | "paid"
  | "archive"
  | "unarchive"
  | "cancel"
  | "details";
const totalOf = (o: Order) => money(+(+o.total).toFixed(2));

/** The actions of one order (empty when the database sent none). */
export const actsOf = (ctx: Pick<Ctx, "acts">, id: string): StaffAction[] => ctx.acts?.[id]?.actions ?? [];

function Acts({
  o,
  ctx,
  teams,
  onAct,
  onPass,
}: {
  o: Order;
  ctx: Ctx;
  teams: Team[];
  onAct: (a: OrderAct, o: Order) => void;
  onPass: (o: Order, teamId: string) => void;
}) {
  const acts = actsOf(ctx, o.id),
    has = (a: StaffAction) => acts.includes(a);
  const b = (act: OrderAct, label: string, cls = "") => (
    <button key={act} className={btn("sm " + cls)} data-oact={act} onClick={() => onAct(act, o)}>
      {label}
    </button>
  );
  const proofWaiting = (ctx.acts?.[o.id]?.stage ?? o.stage) === "proof_review";
  const applicants = ctx.acts?.[o.id]?.applicants ?? 0;
  return (
    <div className="ord-acts">
      {has("accept") ? b("accept", "Accept order", "primary") : null}
      {has("start_job") ? b("start", "Start work", "primary") : null}
      {has("send_proof")
        ? b("complete", proofWaiting ? "Add more proof" : "Send proof", proofWaiting ? "ghost" : "primary")
        : null}
      {has("check_proof") ? b("closeout", "Check proof", "primary") : null}
      {has("record_payout") ? b("closeout", "Pay booster", "primary") : null}
      {/* 29: payout gate — why the booster can't be paid yet (Payouts permission only) */}
      {ctx.acts?.[o.id]?.payout_wait ? (
        <p className="payout-wait" data-payout-wait>
          {ctx.acts?.[o.id]?.payout_wait}
        </p>
      ) : null}
      {has("view_proof") && !has("check_proof") && !has("record_payout")
        ? b("closeout", "Proof & payment", "ghost")
        : null}
      {has("release_job") ? b("release", "Release job", "ghost") : null}
      {has("request_release") ? b("request_release", "Ask to release", "ghost") : null}
      {/* the job board (27_job_board.sql): applicants and release requests are answered in Details */}
      {has("approve_release") ? (
        <button key="rel" className={btn("sm p1")} data-oact="release-request" onClick={() => onAct("details", o)}>
          Release request
        </button>
      ) : null}
      {has("accept_application") ? (
        <button key="apps" className={btn("sm p1")} data-oact="applicants" onClick={() => onAct("details", o)}>
          {applicants === 1 ? "1 applicant" : `${applicants} applicants`}
        </button>
      ) : null}
      {has("reopen") ? b("reopen", "Reopen", "ghost") : null}
      {has("take") ? b("take", "Take it", "ghost") : null}
      {has("pass") ? (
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
      {has("decline") ? b("decline", "Pass back to the owner", "ghost danger-b") : null}
      {has("mark_paid") ? b("paid", "Mark paid", "ghost") : null}
      {has("archive") ? b("archive", "Archive", "ghost") : null}
      {has("unarchive") ? b("unarchive", "Restore", "ghost") : null}
      {has("cancel") ? b("cancel", "Cancel", "ghost danger-b") : null}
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
          stage = ctx.acts?.[o.id]?.stage ?? o.stage,
          acts = <Acts o={o} ctx={ctx} teams={teams} onAct={onAct} onPass={onPass} />;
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
                <StageBadge stage={stage} who="staff" />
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
              <StageBadge stage={stage} who="staff" />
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
    // focusable so keyboard users can scroll the columns sideways (axe: scrollable-region-focusable)
    <div className="board" tabIndex={0} role="region" aria-label="Orders by status">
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
