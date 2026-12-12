"use client";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useUi } from "@/lib/ui-store";
import { marketCancelUnpaid, marketConfirm, marketFriendly, marketOrder } from "@/lib/supabase/rpc/market";
import { useAuth } from "@/features/auth/store";
import { money } from "@/features/sell/lib";
import type { ClientOrder } from "./types";

const when = (s: string | null | undefined) =>
  s ? new Date(s).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }) : "";

/** The marketplace part of an MK- order on the track page (market_order in 22_seller_market.sql): what the seller
 *  did, "I received it" and cancelling before paying. Only the buyer's own account gets these; anyone else with
 *  the code still sees the normal order card. */
export function MarketPanel({ o, refresh }: { o: ClientOrder; refresh: () => unknown }) {
  const auth = useAuth();
  const openLogin = useUi((u) => u.openLogin);
  const uid = auth.session?.user.id ?? "";
  const q = useQuery({
    queryKey: ["mk-order", o.code, uid, o.status, o.payment_status],
    queryFn: () => marketOrder(o.code),
    enabled: !!uid && auth.ready,
    retry: false,
  });
  const [busy, setBusy] = useState(false);
  const [sure, setSure] = useState(false);
  const act = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    try {
      await fn();
      toast(ok);
      await Promise.all([q.refetch(), refresh()]);
    } catch (e) {
      toast(marketFriendly(e), true);
    } finally {
      setBusy(false);
      setSure(false);
    }
  };

  if (!auth.ready) return null;
  if (!uid)
    return (
      <section className="mk-track" aria-label="Marketplace order">
        <p>Sign in with the account that bought this to confirm delivery or cancel it.</p>
        <button type="button" className={btn("ghost sm")} onClick={() => void openLogin("in")}>
          Sign in
        </button>
      </section>
    );
  if (q.isError)
    return (
      <section className="mk-track" aria-label="Marketplace order">
        <p className="err">{marketFriendly(q.error)}</p>
      </section>
    );
  const m = q.data;
  if (q.isPending) return <p className="muted mk-track">Loading the marketplace details…</p>;
  if (!m)
    return (
      <section className="mk-track" aria-label="Marketplace order">
        <p className="muted">Only the account that bought this order can confirm or cancel it.</p>
      </section>
    );
  const seller = m.seller || "The seller";
  const canConfirm = m.state === "paid" || m.state === "delivered";
  return (
    <section className="mk-track" aria-labelledby="mk-track-h">
      <h2 id="mk-track-h" className="ah-h3">
        Marketplace order
      </h2>
      <dl className="mk-track-facts">
        <div>
          <dt>Seller</dt>
          <dd>{seller}</dd>
        </div>
        <div>
          <dt>Quantity</dt>
          <dd>
            {m.qty.toLocaleString()} × {money(m.unit_price)}
          </dd>
        </div>
        <div>
          <dt>Total</dt>
          <dd>{money(m.gross)}</dd>
        </div>
      </dl>
      <p className="mk-track-state" aria-live="polite">
        {m.state === "awaiting_payment"
          ? `Pay below and ${seller} is told to deliver. Unpaid orders are cancelled after a while and the stock goes back.`
          : m.state === "paid"
            ? `Paid, thank you. ${seller} has been told to deliver. If it already arrived, confirm below.`
            : m.state === "delivered"
              ? `${seller} marked it delivered on ${when(m.delivered_at)}. Check it, then confirm below.`
              : m.state === "completed"
                ? `Completed${m.completed_at ? ` on ${when(m.completed_at)}` : ""}. Thanks for buying on Gamers House!`
                : m.state === "refunded"
                  ? "This order was refunded."
                  : "This order was cancelled."}
      </p>
      {m.delivery_note && (m.state === "delivered" || m.state === "completed") ? (
        <blockquote className="mk-track-note">
          <b>Delivery note from {seller}</b>
          <span>{m.delivery_note}</span>
        </blockquote>
      ) : null}
      {m.state === "delivered" && m.release_after ? (
        <p className="muted small">
          Not right? Report a problem below before {when(m.release_after)}. After that the order completes by itself and{" "}
          {seller} is paid.
        </p>
      ) : null}
      {canConfirm ? (
        <div className="mk-track-acts">
          <button
            type="button"
            className={btn("primary")}
            disabled={busy}
            onClick={() => void act(() => marketConfirm(o.code), "Thanks! The seller will be paid.")}
          >
            I received it
          </button>
          <small className="muted">Only confirm once everything arrived. The seller is paid after this.</small>
        </div>
      ) : null}
      {m.state === "awaiting_payment" && o.payment_status === "unpaid" ? (
        <div className="mk-track-acts">
          {sure ? (
            <>
              <button
                type="button"
                className={btn("danger sm")}
                disabled={busy}
                onClick={() => void act(() => marketCancelUnpaid(o.code), "Order cancelled")}
              >
                Yes, cancel this order
              </button>
              <button type="button" className={btn("ghost sm")} disabled={busy} onClick={() => setSure(false)}>
                Keep it
              </button>
            </>
          ) : (
            <button type="button" className={btn("ghost sm")} onClick={() => setSure(true)}>
              Cancel order
            </button>
          )}
        </div>
      ) : null}
    </section>
  );
}
