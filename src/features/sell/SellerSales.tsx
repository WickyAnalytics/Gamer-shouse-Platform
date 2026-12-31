"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import * as M from "@/lib/supabase/rpc/market";
import type { SellerSale } from "@/lib/supabase/rpc/market";
import { DEAL, money } from "./lib";

// The seller's sales. Paid orders only (unpaid ones aren't the seller's business yet). The seller never sees the
// buyer's e-mail or Discord: they write to the buyer here, on the order, and the buyer answers on the order page.

const when = (t: string | null) =>
  t ? new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "";

export function SellerSales({ protectionDays }: { protectionDays: number }) {
  const [state, setState] = useState<"open" | "all">("open");
  const q = useQuery({ queryKey: ["my-sales", state], queryFn: () => M.sellerSales(state), refetchInterval: 60_000 });
  return (
    <>
      <div className="row l sell-bar">
        <div className="ah-tabs is-p2" role="group" aria-label="Show">
          {(
            [
              ["open", "To deliver"],
              ["all", "All sales"],
            ] as const
          ).map(([k, l]) => (
            <button key={k} type="button" className="ah-tab" aria-pressed={state === k} onClick={() => setState(k)}>
              {l}
            </button>
          ))}
        </div>
        <small className="muted">
          After you mark a sale delivered, the buyer has {protectionDays} days to confirm or open a dispute.
        </small>
      </div>
      {q.error ? (
        <p className="err">{M.marketFriendly(q.error)}</p>
      ) : !q.data ? (
        <p className="muted" aria-busy="true">
          Loading…
        </p>
      ) : !q.data.length ? (
        <div className="mem-empty">
          <b>{state === "open" ? "Nothing to deliver" : "No sales yet"}</b>
          <p className="muted">Paid orders for your offers show up here. Unpaid orders wait until the buyer pays.</p>
        </div>
      ) : (
        <ul className="sell-sales">
          {q.data.map((s) => (
            <Sale key={s.order} s={s} />
          ))}
        </ul>
      )}
    </>
  );
}

function Sale({ s }: { s: SellerSale }) {
  const qc = useQueryClient();
  const [busy, setBusy] = useState(false);
  const reload = () =>
    Promise.all([qc.invalidateQueries({ queryKey: ["my-sales"] }), qc.invalidateQueries({ queryKey: ["my-seller"] })]);
  const d = DEAL[s.state];
  const line = s.items[0];
  return (
    <li className="sell-sale" data-sale={s.code}>
      <div className="sell-sale-head">
        <div>
          <small className="ah-caps">
            {s.code} · {when(s.created_at)}
          </small>
          <b>
            {s.qty} × {line?.title ?? "Offer"}
          </b>
          <small className="muted">
            {s.game_name}
            {line?.unit ? ` · per ${line.unit}` : ""} · buyer {s.buyer}
          </small>
        </div>
        <span className={`ah-px ${d.tone}`}>{d.label}</span>
      </div>
      {s.dispute ? (
        <p className="sell-banner" role="status">
          The buyer opened a dispute. The money stays on hold until support settles it; reply to the buyer below.
        </p>
      ) : null}
      {s.notes ? (
        <p className="sell-notes">
          <b>Buyer&apos;s details:</b> {s.notes}
        </p>
      ) : null}
      <dl className="sell-sale-money">
        <div>
          <dt>Buyer paid</dt>
          <dd>{money(s.gross)}</dd>
        </div>
        {+(s.refunded ?? 0) > 0 ? (
          <div>
            <dt>Sent back to the buyer</dt>
            <dd>−{money(s.refunded)}</dd>
          </div>
        ) : null}
        <div>
          <dt>Commission</dt>
          <dd>−{money(s.commission)}</dd>
        </div>
        <div>
          <dt>You receive</dt>
          <dd>
            <b>{money(s.seller_amount)}</b>
            {s.paid_out ? <small className="muted"> · paid</small> : null}
          </dd>
        </div>
      </dl>
      {s.state === "delivered" && s.release_after ? (
        <p className="muted">
          Delivered {when(s.delivered_at)}. Completes by itself on {when(s.release_after)} if the buyer doesn&apos;t
          confirm sooner.
        </p>
      ) : null}
      {s.state === "paid" ? (
        <form
          className="sell-deliver"
          onSubmit={async (e) => {
            e.preventDefault();
            const note = String(new FormData(e.currentTarget).get("note") || "");
            if (!confirm("Mark this order delivered? Only do this after the buyer has the goods.")) return;
            setBusy(true);
            try {
              await M.sellerDeliver(s.order, note);
              toast("Marked delivered. The buyer can confirm now.");
              await reload();
            } catch (err) {
              toast(M.marketFriendly(err), true);
            } finally {
              setBusy(false);
            }
          }}
        >
          <label>
            Delivery note (optional, the buyer sees it)
            <input name="note" maxLength={1000} placeholder="e.g. Traded at 18:40 to character Hero" />
          </label>
          <button className={btn("primary sm")} disabled={busy}>
            Mark delivered
          </button>
        </form>
      ) : null}
      <Thread s={s} />
    </li>
  );
}

function Thread({ s }: { s: SellerSale }) {
  const qc = useQueryClient();
  const [busy, setBusy] = useState(false);
  const open = s.state === "paid" || s.state === "delivered" || s.state === "completed";
  if (!open && !s.messages.length) return null;
  return (
    <details className="sell-thread" open={s.state === "paid" || s.dispute}>
      <summary>Messages with the buyer ({s.messages.length})</summary>
      {s.messages.length ? (
        <ol className="sell-msgs">
          {s.messages.map((m, i) => (
            <li key={i} className={`sell-msg is-${m.sender}`}>
              <small>
                {m.sender === "seller" ? "You" : m.sender === "client" ? "Buyer" : m.name || "Gamer's House"} ·{" "}
                {when(m.at)}
              </small>
              <p dir="auto">{m.body}</p>
            </li>
          ))}
        </ol>
      ) : (
        <p className="muted">No messages yet.</p>
      )}
      {open ? (
        <form
          className="sell-reply"
          onSubmit={async (e) => {
            e.preventDefault();
            const form = e.currentTarget;
            const body = String(new FormData(form).get("body") || "").trim();
            if (!body) return;
            setBusy(true);
            try {
              await M.sellerMessage(s.order, body);
              form.reset();
              await qc.invalidateQueries({ queryKey: ["my-sales"] });
            } catch (err) {
              toast(M.marketFriendly(err), true);
            } finally {
              setBusy(false);
            }
          }}
        >
          <label className="sr-only" htmlFor={`msg-${s.order}`}>
            Message to the buyer
          </label>
          <input
            id={`msg-${s.order}`}
            name="body"
            maxLength={1000}
            placeholder="Write to the buyer"
            autoComplete="off"
          />
          <button className={btn("ghost sm")} disabled={busy}>
            Send
          </button>
        </form>
      ) : null}
    </details>
  );
}
