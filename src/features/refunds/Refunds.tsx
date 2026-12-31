"use client";
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { formDialog } from "@/features/admin/dialog-host";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing/lib/money";
import { routes } from "@/lib/routes";
import { paymentRefund } from "@/lib/supabase/edge";
import {
  refundCancel,
  refundComplete,
  refundCompletePartial,
  refundRequestByCode,
  refundsAdmin,
  type RefundRow,
  type RefundStatus,
} from "@/lib/supabase/rpc/refunds";

// The Refunds tab of /trust/ (33_refunds.sql, Phase 8). A request does nothing by itself: PayPal refunds are sent with one more
// button press, and crypto or hand-paid orders are marked refunded after the admin sent the money. Partial refunds (39) come
// only from a problem report and are recorded with the amount.
export const refundsKey = (status: string) => ["refunds-admin", status] as const;
const ST: Record<RefundStatus, string> = {
  pending: "Waiting",
  done: "Refunded",
  failed: "Failed",
  cancelled: "Cancelled",
};
const when = (t: string) => new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" });

export function RefundsPanel() {
  const qc = useQueryClient();
  const [status, setStatus] = useState("all");
  const [busy, setBusy] = useState<string | null>(null);
  const q = useQuery({ queryKey: refundsKey(status), queryFn: () => refundsAdmin(status), retry: false });
  const reload = () => qc.invalidateQueries({ queryKey: ["refunds-admin"] });
  const act = async (id: string, fn: () => Promise<unknown>, ok: (v: unknown) => string) => {
    setBusy(id);
    try {
      toast(ok(await fn()));
    } catch (e) {
      toast((e as Error).message || String(e), true);
    } finally {
      setBusy(null);
      await reload();
    }
  };
  return (
    <div className="refunds">
      <p className="muted">
        Asking for a refund moves no money. For a PayPal payment, press <b>Send through PayPal</b>. For crypto or an
        order paid by hand, send the money back yourself, then press <b>Mark refunded</b>. When a full refund is done the
        order becomes “Refunded”, the booster’s earning is reversed in the ledger and the buyer gets a message. A{" "}
        <b>partial</b> refund comes from a problem report: you send it by hand and write the amount; the order stays paid
        and the booster’s earning does not change. On a marketplace sale the seller’s share goes down with it. While a refund is waiting, the booster can’t be paid.
      </p>
      <form
        id="rf-new"
        className="sup-form"
        onSubmit={(e) => {
          e.preventDefault();
          const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
          const code = f.code!.value.trim(),
            reason = f.reason!.value.trim();
          void act(
            "new",
            () =>
              refundRequestByCode(code, reason).then((r) => {
                (e.target as HTMLFormElement).reset?.();
                return r;
              }),
            (r) =>
              (r as { method: string }).method === "paypal"
                ? "Refund requested. Press “Send through PayPal” to send it"
                : "Refund requested. Send the money back, then press “Mark refunded”",
          );
        }}
      >
        <label>
          Order code
          <input name="code" required placeholder="GH-XXXXXXXX" autoComplete="off" />
        </label>
        <label>
          Why is it refunded?
          <input
            name="reason"
            required
            minLength={5}
            maxLength={500}
            placeholder="Client cancelled before the work started"
          />
        </label>
        <button className={btn("primary")} disabled={busy === "new"}>
          Ask for a refund
        </button>
      </form>
      <div className="row tr-filter">
        <label htmlFor="rf-st">Show</label>
        <select id="rf-st" value={status} onChange={(e) => setStatus(e.target.value)}>
          {[
            ["all", "All"],
            ["pending", "Waiting"],
            ["failed", "Failed"],
            ["done", "Refunded"],
            ["cancelled", "Cancelled"],
          ].map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </div>
      {q.error ? (
        <p className="err" role="alert">
          {(q.error as Error).message}
        </p>
      ) : !q.data ? (
        <p className="muted" aria-busy="true">
          Loading…
        </p>
      ) : !q.data.length ? (
        <p className="muted">No refunds here.</p>
      ) : (
        <ul className="tr-list" aria-label="Refunds">
          {q.data.map((r) => (
            <Row key={r.id} r={r} busy={busy === r.id} act={act} />
          ))}
        </ul>
      )}
    </div>
  );
}

/** A partial refund is recorded with the amount really sent and how it was sent. */
function openPartial(
  r: RefundRow,
  act: (id: string, fn: () => Promise<unknown>, ok: (v: unknown) => string) => Promise<void>,
) {
  return formDialog(
    "Mark partial refund as sent",
    <>
      <h3>Partial refund for {r.order}</h3>
      <p className="muted">
        Send the money to the customer first. The order stays paid and{" "}
        {r.market
          ? "the seller is paid as if the sale was that much smaller"
          : "the booster keeps the full earning"}
        . This cannot be undone.
      </p>
      <label>
        Amount you sent ($)
        <input name="amount" type="number" min="0.01" step="0.01" max={r.total} defaultValue={r.amount} required />
      </label>
      <label>
        How you sent it
        <input name="note" minLength={3} maxLength={500} required placeholder="Bank transfer, transaction 1234" />
      </label>
    </>,
    async (x) => {
      // errors stay in the dialog; on success the list reloads
      await refundCompletePartial(r.id, Number(x.amount), x.note!.trim());
      await act(
        r.id,
        async () => null,
        () => "Partial refund recorded",
      );
    },
  );
}

function Row({
  r,
  busy,
  act,
}: {
  r: RefundRow;
  busy: boolean;
  act: (id: string, fn: () => Promise<unknown>, ok: (v: unknown) => string) => Promise<void>;
}) {
  const open = r.status === "pending" || r.status === "failed";
  return (
    <li className="tr-item card" data-refund={r.order} data-status={r.status}>
      <div className="tr-dh">
        <Link href={routes.track(r.order)}>
          <b>{r.order}</b>
        </Link>{" "}
        <span className="muted">
          {r.client || ""} · {money(r.amount)} · {r.method === "paypal" ? "PayPal" : "By hand"} · asked{" "}
          {when(r.requested_at)}
        </span>{" "}
        {r.partial ? <span className="st-tag">Partial</span> : null}{" "}
        <span className={`st-tag rf-${r.status}`}>{ST[r.status]}</span>
      </div>
      <p dir="auto">
        {r.reason}
        {r.dispute ? <span className="muted"> · from a problem report</span> : null}
      </p>
      {r.error ? <p className="err">{r.error}</p> : null}
      {r.ref ? <p className="muted small">Reference: {r.ref}</p> : null}
      {r.partial && r.note ? <p className="muted small">Note: {r.note}</p> : null}
      {r.paid_out && open && !r.partial ? (
        <p className="muted small">The booster was already paid: after the refund their balance goes negative.</p>
      ) : null}
      {r.done_at ? <p className="muted small">Done {when(r.done_at)}</p> : null}
      {open ? (
        <div className="row">
          {r.method === "paypal" ? (
            <button
              type="button"
              className={btn("primary sm")}
              disabled={busy}
              onClick={() => {
                if (
                  !window.confirm(
                    `Refund ${money(r.amount)} for ${r.order} through PayPal? This sends real money back (test money in test mode).`,
                  )
                )
                  return;
                void act(
                  r.id,
                  () => paymentRefund(r.id),
                  (v) =>
                    (v as { status: string; message?: string }).status === "pending"
                      ? ((v as { message?: string }).message ?? "PayPal is processing the refund")
                      : "Refund sent through PayPal",
                );
              }}
            >
              {r.status === "failed" ? "Try PayPal again" : "Send through PayPal"}
            </button>
          ) : null}
          <button
            type="button"
            className={btn("ghost sm")}
            disabled={busy}
            onClick={() => {
              if (r.partial) {
                void openPartial(r, act);
                return;
              }
              const ref = window.prompt(
                `Mark ${r.order} as refunded.\nWrite how you sent it (transaction id, bank reference…). You can leave it empty.`,
              );
              if (ref === null) return;
              void act(
                r.id,
                () => refundComplete(r.id, ref.trim() || undefined),
                () => "Marked as refunded",
              );
            }}
          >
            Mark refunded
          </button>
          {r.status === "pending" ? (
            <button
              type="button"
              className={btn("ghost sm")}
              disabled={busy}
              onClick={() => {
                if (!window.confirm(`Cancel the refund request for ${r.order}?`)) return;
                void act(
                  r.id,
                  () => refundCancel(r.id),
                  () => "Refund request cancelled",
                );
              }}
            >
              Cancel
            </button>
          ) : null}
        </div>
      ) : null}
    </li>
  );
}
