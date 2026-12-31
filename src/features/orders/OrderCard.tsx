"use client";
import Link from "next/link";
import { Fragment, useState } from "react";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { safeUrl } from "@/lib/url";
import {
  claimOrder,
  confirmOrder,
  openDispute,
  submitReview,
  type BuyerAction,
  type TimelineStep,
} from "@/lib/supabase/rpc/orders";
import { money } from "@/features/pricing/lib/money";
import { useAuth } from "@/features/auth/store";
import { useUi } from "@/lib/ui-store";
import { PayButtons } from "@/features/payments/PayButtons";
import { UsePoints } from "@/features/account/UsePoints";
import { payMethods } from "@/features/payments/PayChips";
import { OrderChat } from "./OrderChat";
import { StageBadge } from "./StageBadge";
import { fmt, PAY, STATUS, type ClientOrder, type OrderPay } from "./types";

const CONFIRM_NOTE = "Press the button once the work is really done. Your team then knows you are happy.";
const STEPS = ["pending", "in_progress", "completed"] as const;

/** May the buyer use this button? The track page gets `actions` from the database (order_view_code, 26_order_stage.sql);
 *  My orders (my_orders) and a database without 26 don't send it, so those fall back to the flags they always sent. */
export const buyerCan = (o: ClientOrder, a: BuyerAction) =>
  o.actions
    ? o.actions.includes(a)
    : a === "confirm"
      ? o.status === "completed" && !o.client_confirmed_at
      : a === "review"
        ? !!o.can_review
        : a === "open_dispute"
          ? !!o.can_dispute
          : a === "pay"
            ? !!o.pay?.can_pay
            : true;

/** The client's steps (29_confirm_and_payout_gate.sql, order_timeline): Paid → Booster assigned → In progress → Proof under
 *  review → Done, please confirm → Completed. The database decides each step's state and date. */
export function Timeline({ steps }: { steps: TimelineStep[] }) {
  return (
    <ol className="progress order-steps" aria-label="Order progress">
      {steps.map((s) => (
        <li
          key={s.key}
          className={s.state === "todo" ? undefined : s.state}
          aria-current={s.state === "now" ? "step" : undefined}
        >
          <span className="dot">{s.state === "done" ? <Icon name="check" size={14} /> : null}</span>
          <b>{s.label}</b>
          {s.at && s.state === "done" ? <small className="muted">{fmt(s.at)}</small> : null}
          <span className="sr-only">
            {s.state === "done" ? " (done)" : s.state === "now" ? " (current step)" : " (not yet)"}
          </span>
        </li>
      ))}
    </ol>
  );
}

/** Tell the support chat widget (step 8) to open the thread a problem report created. */
export const attachSupportChat = (thread: string, token: string) =>
  window.dispatchEvent(new CustomEvent("gh:chat-attach", { detail: { thread, token } }));

/** What the order code alone shows (47): the game, the stage and the dates, and how to get the rest. */
function LimitedCard({ o, discord, refresh }: { o: ClientOrder; discord?: string | null; refresh: () => unknown }) {
  const signed = useAuth((s) => !!s.session);
  const openLogin = useUi((s) => s.openLogin);
  const [busy, setBusy] = useState(false);
  const d = safeUrl(discord);
  const claim = async () => {
    setBusy(true);
    try {
      await claimOrder(o.code);
      toast("Order added to your account");
      await refresh();
    } catch (e) {
      toast((e as Error).message || "Something went wrong", true);
    }
    setBusy(false);
  };
  return (
    <article className="card order-card" data-limited={o.code}>
      <div className="oc-head">
        <div>
          <b className="code">{o.code}</b>
          <span className="muted"> · {o.game || "Custom request"}</span>
        </div>
        <span className="oc-badges">
          <StageBadge stage={o.stage} />
        </span>
      </div>
      <p className="muted small">
        Placed {fmt(o.created_at)}
        {o.completed_at ? ` · Completed ${fmt(o.completed_at)}` : ""}
        {o.client_confirmed_at ? ` · Confirmed ${fmt(o.client_confirmed_at)}` : ""}
      </p>
      {o.can_claim ? (
        <div className="confirm-box">
          <button type="button" className={btn("primary")} data-claim={o.code} disabled={busy} onClick={() => void claim()}>
            Add this order to my account
          </button>
          <small className="muted">You ordered it with the e-mail of this account.</small>
        </div>
      ) : (
        <div className="notice">
          <p>
            <b>Is this your order?</b>{" "}
            {o.has_account
              ? "Sign in with the account that placed it to pay, chat or confirm."
              : "Open it with the private link you got when you ordered. Lost the link? Sign in with the e-mail you ordered with, or contact support."}
          </p>
          {signed ? null : (
            <button type="button" className={btn("primary sm")} onClick={() => void openLogin("in")}>
              Sign in
            </button>
          )}
        </div>
      )}
      {d ? (
        <a className={btn("ghost")} href={d} target="_blank" rel="noopener">
          <Icon name="chat" size={16} /> Contact support on Discord
        </a>
      ) : null}
    </article>
  );
}

/** One order for its client (legacy orders.orderCard). `refresh` reloads it after an action. */
export function OrderCard(p: Parameters<typeof FullCard>[0]) {
  return p.o.limited ? <LimitedCard o={p.o} discord={p.discord} refresh={p.refresh} /> : <FullCard {...p} />;
}

function FullCard({
  o,
  discord,
  refresh,
  market,
}: {
  o: ClientOrder;
  discord?: string | null;
  refresh: () => unknown;
  /** Marketplace (MK-) orders: the seller part replaces the boosting status text and "confirm the job". */
  market?: React.ReactNode;
}) {
  const at = STEPS.indexOf(o.status as (typeof STEPS)[number]);
  const needConfirm = buyerCan(o, "confirm");
  const d = safeUrl(discord);
  const confirm = async () => {
    try {
      await confirmOrder(o.code);
      toast("Thanks! The team knows the job is done.");
      await refresh();
    } catch (e) {
      toast((e as Error).message || "Something went wrong", true);
    }
  };
  return (
    <article className="card order-card">
      <div className="oc-head">
        <div>
          <b className="code">{o.code}</b>
          <span className="muted"> · {o.game || "Custom request"}</span>
        </div>
        <span className="oc-badges">
          <StageBadge stage={o.stage} />
          <span className={`badge s-${o.status}`}>{STATUS[o.status]}</span>
        </span>
      </div>
      {o.status === "cancelled" ? (
        <p className="notice">This order was cancelled. Contact us on Discord if you think that’s a mistake.</p>
      ) : (
        <>
          {o.timeline?.length && !market ? (
            <Timeline steps={o.timeline} />
          ) : (
            <ol className="progress" aria-label="Order progress">
              {STEPS.map((s, i) => (
                <li key={s} className={i < at ? "done" : i === at ? "now" : undefined}>
                  <span className="dot">
                    {i < at || (i === at && s === "completed") ? <Icon name="check" size={14} /> : null}
                  </span>
                  <b>{STATUS[s]}</b>
                </li>
              ))}
            </ol>
          )}
          {market ? (
            market
          ) : (
            <>
              <p className="status-text">
                {o.status === "pending"
                  ? o.payment_plan === "upfront" && o.payment_status !== "paid"
                    ? "We received your order. Please pay to get it started: a booster picks it up as soon as the payment is confirmed."
                    : "We received your order. A booster will pick it up soon."
                  : o.status === "in_progress"
                    ? `${o.assigned_name ? o.assigned_name + " is" : "We are"} working on your order.`
                    : (o.client_confirmed_at
                        ? "You confirmed the job is done."
                        : "The team marked the work as done. Please check it and confirm below.") +
                      (o.payment_status === "unpaid"
                        ? " Payment is still due. Your team will mark it paid once you settle it."
                        : "")}
              </p>
              {needConfirm ? (
                <div className="confirm-box">
                  <button className={btn("primary")} data-confirm={o.code} onClick={() => void confirm()}>
                    Confirm the job is done
                  </button>
                  <small className="muted">{CONFIRM_NOTE}</small>
                  {o.confirm_due ? (
                    <small className="muted" data-confirm-due={o.confirm_due}>
                      If you don’t press it and don’t report a problem, the order confirms itself on{" "}
                      {fmt(o.confirm_due)}.
                    </small>
                  ) : null}
                </div>
              ) : null}
            </>
          )}
        </>
      )}
      {o.status !== "cancelled" ? <OrderChat code={o.code} /> : null}
      {o.items?.length ? (
        <ul className="ledger o-list">
          {o.items.map((i, k) => (
            <li key={k}>
              <span className="l-t">
                {i.title} ×{i.qty}
                {i.opts ? <small>{i.opts}</small> : null}
              </span>
              <span className="l-d" />
              <b className="l-p">{i.price != null ? money(+(i.price * i.qty).toFixed(2)) : "Quote"}</b>
            </li>
          ))}
        </ul>
      ) : null}
      <div className="oc-foot">
        <span>
          <span className="muted">Total</span>{" "}
          {o.discount_percent ? (
            <small className="muted">
              ({o.discount_percent}% off with {o.discount_code}){" "}
            </small>
          ) : null}
          <b>{o.total ? money(+(+o.total).toFixed(2)) : "To be quoted"}</b>
        </span>
        <span className={`badge p-${o.payment_status}`}>{PAY[o.payment_status]}</span>
        <span className="muted">
          {market
            ? "You pay Gamers House, the seller is paid after you confirm"
            : o.payment_plan === "upfront"
              ? "Payment before the work starts"
              : "Pays after the work is done (older order)"}
        </span>
      </div>
      {market ? null : (
        <p className="muted small">
          {o.category ? (
            <>
              Category: <b>{o.category}</b> ·{" "}
            </>
          ) : null}
          Team: <b>{o.team || ""}</b>
          {o.team_confirmed ? "" : " · to be confirmed"}
        </p>
      )}
      <p className="muted small">
        Placed {fmt(o.created_at)}
        {o.completed_at ? ` · Completed ${fmt(o.completed_at)}` : ""}
      </p>
      <PayBox o={o} />
      <TrustBoxes o={o} refresh={refresh} />
      {d ? (
        <a className={btn("ghost")} href={d} target="_blank" rel="noopener">
          <Icon name="chat" size={16} /> Questions? Message us on Discord
        </a>
      ) : null}
    </article>
  );
}

const PST: Record<string, string> = {
  created: "Started",
  pending: "Waiting for payment",
  paid: "Paid",
  partial: "Paid only in part: we will contact you",
  failed: "Failed",
  expired: "Expired",
  cancelled: "Cancelled",
  refunded: "Refunded",
};
/** Pay this order online (the database decides if it can be paid: order_payments in 17_payments.sql). */
function PayBox({ o }: { o: ClientOrder & { pay?: OrderPay | null } }) {
  const p = o.pay;
  const [newTotal, setNewTotal] = useState<number | null>(null);
  if (!p) return null;
  const cfg = p.config || {},
    online = buyerCan(o, "pay") && !!p.can_pay && payMethods(cfg).length > 0,
    list = (p.payments || []).filter((x) => x.status !== "created");
  if (!online && !list.length && !cfg.manual) return null;
  return (
    <section className="pay-box" aria-labelledby={`pay-h-${o.code}`}>
      <h4 id={`pay-h-${o.code}`}>Payment</h4>
      {online ? <UsePoints code={o.code} onTotal={setNewTotal} /> : null}
      {online ? <PayButtons cfg={cfg} code={o.code} amount={newTotal ?? p.amount} /> : null}
      {cfg.manual && p.can_pay !== false ? <p className="muted small">{cfg.manual_text || ""}</p> : null}
      {list.length ? (
        <ul className="pay-list">
          {list.map((x, i) => (
            <li key={i}>
              <span>
                {x.provider === "paypal" ? "PayPal" : "Crypto"}
                {x.test ? " (test)" : ""}
              </span>{" "}
              <b className={`pst-${x.status}`}>{PST[x.status] || x.status}</b>{" "}
              <span className="muted">{money(+x.amount)}</span>
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  );
}

const REASONS: Array<[string, string]> = [
  ["not_started", "The work hasn’t started"],
  ["not_finished", "The work isn’t finished"],
  ["not_as_described", "It’s not what I ordered"],
  ["account_problem", "A problem with my game account"],
  ["payment", "A payment problem"],
  ["other", "Something else"],
];
const RES: Record<string, string> = {
  full_refund: "a full refund",
  partial_refund: "a partial refund",
  redo: "the order will be done again",
  reject: "the request was not accepted",
};

/** Verified review + "Report a problem" (the database decides who may do either: track_order in 16_trust.sql). */
function TrustBoxes({ o, refresh }: { o: ClientOrder; refresh: () => unknown }) {
  const [err, setErr] = useState<{ rv?: string; dp?: string }>({});
  const [busy, setBusy] = useState(false);
  if (!("can_act" in o))
    return o.status === "completed" || o.status === "in_progress" ? (
      <p className="muted small">
        <Link href={routes.track(o.code)}>Open the order page</Link> to write a review or report a problem.
      </p>
    ) : null;
  const send = async (e: React.FormEvent<HTMLFormElement>, kind: "rv" | "dp") => {
    e.preventDefault();
    const f = e.currentTarget,
      v = (n: string) => ((f.elements.namedItem(n) as HTMLInputElement | null)?.value ?? "") as string;
    setErr({});
    setBusy(true);
    try {
      if (kind === "rv") {
        const rating = (f.querySelector<HTMLInputElement>("[name=rating]:checked")?.value ?? "0") as string;
        await submitReview(o.code, +rating, v("body"), v("booster"));
        toast("Thank you for your review!");
      } else {
        const r = (await openDispute(o.code, v("reason"), v("details"))) as { thread: string; token: string };
        toast("Sent. Our support team will reply in the chat.");
        if (r?.thread) attachSupportChat(r.thread, r.token);
      }
      await refresh();
    } catch (er) {
      setErr({ [kind]: (er as Error).message || "Could not send" });
    }
    setBusy(false);
  };
  const bs = o.boosters || [];
  return (
    <>
      {o.review ? (
        <div className="rv-done">
          <b>Your review</b> {"★".repeat(o.review.rating)}
          {"☆".repeat(5 - o.review.rating)}{" "}
          <span className="muted">
            {o.review.status === "pending"
              ? "· waiting for approval"
              : o.review.status === "published"
                ? "· published, thank you!"
                : "· not shown"}
          </span>
          <p dir="auto">{o.review.body}</p>
        </div>
      ) : buyerCan(o, "review") ? (
        <form className="rv-form card-sub" data-code={o.code} onSubmit={(e) => void send(e, "rv")}>
          <h4>How did it go?</h4>
          <p className="muted small">
            Your review shows on the site with a “Verified order” badge and your first name.
          </p>
          <fieldset className="rv-stars">
            <legend>Your rating</legend>
            {[5, 4, 3, 2, 1].map((n) => (
              <Fragment key={n}>
                <input type="radio" id={`rv-${o.code}-${n}`} name="rating" value={n} required />
                <label htmlFor={`rv-${o.code}-${n}`} title={`${n} star${n > 1 ? "s" : ""}`}>
                  <span aria-hidden="true">★</span>
                  <span className="sr-only">
                    {n} star{n > 1 ? "s" : ""}
                  </span>
                </label>
              </Fragment>
            ))}
          </fieldset>
          {bs.length > 1 ? (
            <label>
              Who worked on it?
              <select name="booster">
                <option value="">Not sure</option>
                {bs.map((b) => (
                  <option key={b.slug} value={b.slug}>
                    {b.name}
                  </option>
                ))}
              </select>
            </label>
          ) : bs.length === 1 ? (
            <input type="hidden" name="booster" value={bs[0]!.slug} />
          ) : null}
          <label>
            Your review
            <textarea
              name="body"
              rows={3}
              maxLength={2000}
              minLength={10}
              required
              dir="auto"
              placeholder="What did the team do, and how was it?"
            />
          </label>
          <p className="err" role="alert">
            {err.rv}
          </p>
          <button className={btn("primary sm")} disabled={busy}>
            Send review
          </button>
        </form>
      ) : null}
      {o.dispute ? (
        <p className={o.dispute.status === "open" ? "dp-status warn" : "dp-status"}>
          {o.dispute.status === "open"
            ? "Your problem report is open. We reply in the chat window (bottom right)."
            : `Problem report closed: ${RES[o.dispute.resolution ?? ""] || o.dispute.status}${o.dispute.amount ? ` (${money(+o.dispute.amount)})` : ""}.`}
        </p>
      ) : null}
      {buyerCan(o, "open_dispute") ? (
        <details className="dp-box">
          <summary>Report a problem with this order</summary>
          <form className="dp-form" data-code={o.code} onSubmit={(e) => void send(e, "dp")}>
            <label>
              What went wrong?
              <select name="reason" required defaultValue="">
                <option value="">Pick one</option>
                {REASONS.map(([k, v]) => (
                  <option key={k} value={k}>
                    {v}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Tell us what happened
              <textarea name="details" rows={3} maxLength={2000} minLength={10} required dir="auto" />
            </label>
            <p className="muted small">
              This opens a chat with our support team with your order attached. An admin decides: refund, partial
              refund, redo, or no change.
            </p>
            <p className="err" role="alert">
              {err.dp}
            </p>
            <button className={btn("ghost sm")} disabled={busy}>
              Send to support
            </button>
          </form>
        </details>
      ) : null}
    </>
  );
}
