"use client";
import { useRef } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing/lib/money";
import { openDialog } from "@/features/admin/dialog-host";
import { OrderChat } from "../OrderChat";
import { fmt, PAY, STATUS } from "../types";
import { useCan } from "@/features/auth/store";
import { itemsOf, jobRef, type Order } from "./lib";
import { AttachOrder } from "./AttachOrder";
import { VaultStaff } from "./VaultStaff";
import { StageBadge } from "../StageBadge";
import { adminConfirmForBuyer, type OrderActions, type StaffAction } from "@/lib/supabase/rpc/orders";
import { Applicants } from "@/features/jobs/Applicants";

type Member = { user_id: string; team_id: string; display_name: string; role: string };
type Team = { id: string; name: string };
export type DetailCb = {
  me: string;
  teams: Team[];
  /** what this person can do on this order, from the database (order_views, 26_order_stage.sql) */
  actions?: StaffAction[];
  stage?: string | null;
  /** 39: the order's latest refund (Payments or Orders permission) */
  refund?: OrderActions["refund"];
  onSave: (o: Order, patch: Record<string, unknown>) => Promise<void>;
  /** after an applicant or release decision (27_job_board.sql): reload the list */
  onChanged?: () => Promise<void>;
};
type Event = { at: string; actor_name?: string | null; detail?: string | null };
const totalOf = (o: Order) => money(+(+o.total).toFixed(2));

function Form({
  o,
  events,
  members,
  cb,
  done,
}: {
  o: Order;
  events: Event[];
  members: Member[];
  cb: DetailCb;
  done: () => void;
}) {
  const err = useRef<HTMLParagraphElement>(null);
  const say = (t: string) => {
    if (err.current) err.current.textContent = t;
  };
  const items = itemsOf(o);
  const orders = useCan("orders"),
    payments = useCan("payments");
  const has = (a: StaffAction) => !!cb.actions?.includes(a);
  const canStatus = has("cancel") || has("reopen") || has("start_job");
  // 48: support and the people who only pay read the order; saving belongs to whoever may change something here
  const saves = orders || payments || has("take") || has("pass");
  const jobDone = (extra = "") =>
    `Hi ${o.customer_name}! Your order ${o.code} is completed.${o.payment_status === "unpaid" ? " Payment is still due. Let us know how you’d like to pay." : " Thank you!"}${extra}`;
  const submit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget,
      g = (id: string) => f.querySelector<HTMLInputElement>(id)!.value,
      patch: Record<string, unknown> = {};
    if (g("#od-status") !== o.status) patch.status = g("#od-status");
    if (g("#od-pay") !== o.payment_status) patch.payment_status = g("#od-pay");
    if ((g("#od-assign") || null) !== (o.assigned_to || null)) {
      const m = members.find((x) => x.user_id === g("#od-assign"));
      patch.assigned_to = m?.user_id || null;
      patch.assigned_name = m?.display_name || null;
    }
    if (g("#od-team") !== (o.fulfil_team || "")) patch.__team = g("#od-team");
    if (g("#od-notes") !== (o.staff_notes || "")) patch.staff_notes = g("#od-notes");
    if (patch.status === "in_progress" && !o.assigned_to && !patch.assigned_to) {
      const me = members.find((m) => m.user_id === cb.me);
      if (me) {
        patch.assigned_to = me.user_id;
        patch.assigned_name = me.display_name;
      }
    }
    if (!Object.keys(patch).length) return done();
    try {
      await cb.onSave(o, patch);
      done();
    } catch (er) {
      say((er as Error).message);
    }
  };
  return (
    <form className="dlg-form editor" onSubmit={submit}>
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>Order {o.code}</h3>
        </ModalTitle>
        <button type="button" className="x" data-cancel aria-label="Close" onClick={done}>
          ×
        </button>
      </div>
      <div className="ed-body">
        <p>
          <StageBadge stage={cb.stage} who="staff" />{" "}
          <span className={`badge s-${o.status}`}>{STATUS[o.status as keyof typeof STATUS]}</span>{" "}
          <span className={`badge p-${o.payment_status}`}>{PAY[o.payment_status as keyof typeof PAY]}</span>{" "}
          <span className="muted">
            {o.game_name || "Custom request"} · job {jobRef(o.id)} · placed {fmt(o.created_at)}
          </span>
        </p>
        <p>
          <b>{o.customer_name}</b>
          {o.discord ? (
            <>
              {" "}
              · Discord: <b>{o.discord}</b>
            </>
          ) : null}
          {o.email ? (
            <>
              {" "}
              · <a href={`mailto:${o.email}`}>{o.email}</a>
            </>
          ) : null}
          <br />
          <span className="muted">
            {o.payment_plan === "upfront" ? "Pay first: work can start only after payment" : "Pays after the work is done (older order)"}
          </span>
        </p>
        {!o.client_id && o.kind !== "market" && orders ? (
          <AttachOrder
            o={o}
            onDone={async () => {
              await cb.onChanged?.();
              done();
            }}
          />
        ) : null}
        <VaultStaff orderId={o.id} />
        <OrderChat staff={{ id: o.id, team_id: o.team_id }} />
        {items.length ? (
          <>
            <ul className="ledger o-list">
              {items.map((i, n) => (
                <li key={n}>
                  <span className="l-t">
                    {i.title} ×{i.qty}
                    {i.opts ? <small>{i.opts}</small> : null}
                  </span>
                  <span className="l-d" />
                  <b className="l-p">{i.price != null ? money(+(i.price * i.qty).toFixed(2)) : "Quote"}</b>
                </li>
              ))}
            </ul>
            <p className="o-total">
              <span>Total</span>
              <b>{totalOf(o)}</b>
            </p>
          </>
        ) : null}
        {cb.refund ? (
          <p data-od-refund>
            <b>
              {cb.refund.partial ? "Partial refund" : "Refund"} {money(+cb.refund.amount)}
            </b>{" "}
            <span className="muted">
              {cb.refund.status === "done"
                ? "sent"
                : cb.refund.status === "failed"
                  ? "failed: see the Refunds tab"
                  : "waiting to be sent"}
            </span>
          </p>
        ) : null}
        {o.notes ? <p className="ord-notes">{o.notes}</p> : null}
        <p className="muted">
          {o.category ? (
            <>
              Category: <b>{o.category}</b> ·{" "}
            </>
          ) : null}
          Client chose: <b>{cb.teams.find((t) => t.id === o.requested_team)?.name || "no team"}</b>
        </p>
        <label>
          Team doing this order
          <select id="od-team" disabled={!(has("take") || has("pass"))} defaultValue={o.fulfil_team || ""}>
            <option value="">No team yet</option>
            {cb.teams.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </select>
        </label>
        <div className="two">
          <label>
            Status
            <select id="od-status" defaultValue={o.status} disabled={!canStatus}>
              {Object.entries(STATUS)
                .filter(([k]) => has("cancel") || o.status === "cancelled" || k !== "cancelled")
                .map(([k, v]) => (
                  // Completed is set only by an admin's "Checked" on the proof (20_closeout.sql), not here
                  <option key={k} value={k} disabled={k === "completed" && o.status !== "completed"}>
                    {v}
                    {k === "completed" && o.status !== "completed" ? " (admin ticks Checked)" : ""}
                  </option>
                ))}
            </select>
          </label>
          <label>
            Payment
            {/* Payment moves only unpaid -> paid here ("Mark paid", Payments permission, with a note). Everything else comes from the payment provider or a dispute. */}
            <select id="od-pay" defaultValue={o.payment_status} disabled={!has("mark_paid")}>
              {Object.entries(PAY)
                .filter(([k]) => k === o.payment_status || (o.payment_status === "unpaid" && k === "paid"))
                .map(([k, v]) => (
                  <option key={k} value={k}>
                    {v}
                  </option>
                ))}
            </select>
          </label>
        </div>
        {has("confirm_for_buyer") ? (
          <fieldset>
            <legend>Waiting for the buyer to confirm</legend>
            <label>
              Why do you confirm for the buyer?
              <input id="od-confirm-why" maxLength={500} placeholder="Buyer confirmed on Discord" />
            </label>
            <button
              type="button"
              className={btn("ghost sm")}
              data-confirm-for-buyer
              onClick={async (e) => {
                const why = e.currentTarget.form!.querySelector<HTMLInputElement>("#od-confirm-why")!.value.trim();
                if (why.length < 3) return say("Please write why you confirm for the buyer.");
                if (!window.confirm(`Confirm order ${o.code} for the buyer? The booster can then be paid. This cannot be undone.`))
                  return;
                try {
                  await adminConfirmForBuyer(o.id, why);
                  await cb.onChanged?.();
                  toast("Confirmed for the buyer");
                  done();
                } catch (er) {
                  say((er as Error).message);
                }
              }}
            >
              Confirm for buyer
            </button>
          </fieldset>
        ) : null}
        {has("assign") || has("accept_application") || has("approve_release") ? (
          <Applicants
            orderId={o.id}
            canAccept={has("accept_application")}
            canRelease={has("approve_release")}
            onChanged={async () => {
              await cb.onChanged?.();
              done();
            }}
          />
        ) : null}
        <label>
          Assigned to
          <select id="od-assign" disabled={!has("assign")} defaultValue={o.assigned_to || ""}>
            <option value="">Nobody</option>
            {members
              .filter((m) => m.team_id === o.team_id || m.team_id === o.fulfil_team)
              .map((m) => (
                <option key={m.user_id + m.team_id} value={m.user_id}>
                  {m.display_name}
                </option>
              ))}
          </select>
        </label>
        <label>
          Internal notes (customers never see these)
          <textarea id="od-notes" rows={3} maxLength={3000} readOnly={!(orders || payments)} defaultValue={o.staff_notes || ""} />
        </label>
        <div>
          <b>History</b>
          <ul className="timeline">
            {events.length ? (
              events.map((e, i) => (
                <li key={i}>
                  <span className="muted">{fmt(e.at)}</span> <b>{e.actor_name || ""}</b> {e.detail || ""}
                </li>
              ))
            ) : (
              <li className="muted">No events yet.</li>
            )}
          </ul>
        </div>
        <div className="row l">
          <button
            type="button"
            className={btn("ghost sm")}
            data-copymsg
            onClick={async () => {
              const base = location.href.split("#")[0]!.replace(/dashboard\/?.*$/, "");
              const msg = jobDone(` Track it any time: ${base}track/?code=${o.code}`);
              try {
                await navigator.clipboard.writeText(msg);
                toast("Message copied. Paste it to the customer on Discord.");
              } catch {
                toast(msg);
              }
            }}
          >
            <Icon name="copy" size={14} /> Copy “job done” message
          </button>
        </div>
      </div>
      <p className="err" id="ed-err" role="alert" ref={err} />
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={done}>
          Close
        </button>
        {saves ? (
          <button className={btn("primary")} type="submit">
            Save changes
          </button>
        ) : (
          <span className="muted">You can read this order, not change it.</span>
        )}
      </div>
    </form>
  );
}

export const openOrderDetail = (o: Order, events: Event[], members: Member[], cb: DetailCb) =>
  openDialog<null>(`Order ${o.code}`, (done) => (
    <Form o={o} events={events} members={members} cb={cb} done={() => done(null)} />
  ));
