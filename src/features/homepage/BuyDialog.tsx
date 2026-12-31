"use client";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { deliveryText, marketBuy, marketFriendly, settingsGet, type MarketOffer } from "@/lib/supabase/rpc/market";
import { useAuth } from "@/features/auth/store";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { formPass } from "@/features/spam/turnstile";
import { money } from "@/features/sell/lib";

/** Buy one marketplace offer (market_buy in 22_seller_market.sql). Signed-in buyers only, so the order belongs to
 *  an account that can confirm delivery. The order is created unpaid and the track page takes the payment. */
export function BuyDialog({ o, onClose }: { o: MarketOffer; onClose: () => void }) {
  const auth = useAuth();
  const openLogin = useUi((u) => u.openLogin);
  const router = useRouter();
  const qc = useQueryClient();
  const st = useQuery({ queryKey: ["mk-settings-public"], queryFn: settingsGet, retry: false, staleTime: 10 * 60e3 });
  const days = st.data?.protection_days ?? 3;
  const hours = st.data?.unpaid_hours ?? 24;
  const maxQ = Math.max(o.min_qty, Math.min(o.max_qty, o.stock));
  const [qty, setQty] = useState(String(o.min_qty));
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const n = Math.floor(+qty);
  const qtyOk = Number.isFinite(n) && n >= o.min_qty && n <= maxQ;
  const total = qtyOk ? Math.round(o.price * n * 100) / 100 : 0;
  const unit = o.unit || "unit";
  const own = auth.session?.user.id;
  const buys = useCanBuy();

  return (
    <Dialog open onOpenChange={(v) => !v && !busy && onClose()} title="Buy this offer">
      <div className="mk-buy">
        <div className="mk-buy-sum">
          <span className="mk-offer-cat">
            {o.game_name} · {o.category}
          </span>
          <b className="mk-buy-t">{o.title}</b>
          <span className="muted">
            Sold by <b>{o.seller.name}</b> · {money(o.price)} per {unit}
            {o.delivery_minutes ? ` · delivers in ${deliveryText(o.delivery_minutes)}` : ""}
          </span>
        </div>
        {!own ? (
          <div className="mk-buy-in">
            <p>Sign in to buy. The order is tied to your account, so only you can confirm it arrived.</p>
            <button
              type="button"
              className={btn("primary")}
              onClick={() => {
                onClose();
                void openLogin("in");
              }}
            >
              Sign in or create account
            </button>
          </div>
        ) : !buys ? (
          <CantBuy />
        ) : (
          <form
            className="stack-f sell-form"
            onSubmit={async (e) => {
              e.preventDefault();
              if (!qtyOk) return;
              const form = e.currentTarget;
              const f = new FormData(form);
              const v = (k: string) => String(f.get(k) ?? "").trim();
              const where = v("deliver_to");
              const notes = [where && `Deliver to: ${where}`, v("notes")].filter(Boolean).join("\n\n");
              setBusy(true);
              setErr("");
              try {
                const pass = await formPass(form, "order");
                const code = await marketBuy({
                  pass,
                  listing: o.id,
                  qty: n,
                  name: v("name"),
                  discord: v("discord"),
                  notes,
                });
                void qc.invalidateQueries({ queryKey: ["mk-offers"] });
                toast(`Order ${code} placed. Pay now to send it to the seller.`);
                onClose();
                router.push(routes.track(code));
              } catch (er) {
                setErr(marketFriendly(er));
                setBusy(false);
              }
            }}
          >
            <label>
              How many? ({o.min_qty.toLocaleString()} to {maxQ.toLocaleString()}
              {o.unit ? `, each is ${o.unit}` : ""})
              <input
                name="qty"
                type="number"
                inputMode="numeric"
                min={o.min_qty}
                max={maxQ}
                step={1}
                required
                value={qty}
                onChange={(e) => setQty(e.target.value)}
                aria-describedby="mk-buy-total"
              />
            </label>
            <p id="mk-buy-total" className="mk-buy-total" aria-live="polite">
              Total <b>{qtyOk ? money(total) : "—"}</b>
              {qtyOk ? null : (
                <small className="err">
                  {" "}
                  Choose between {o.min_qty} and {maxQ}.
                </small>
              )}
            </p>
            <label>
              Where should it be delivered?
              <input
                name="deliver_to"
                required
                maxLength={300}
                placeholder="e.g. character name and server"
                autoComplete="off"
              />
            </label>
            <div className="two">
              <label>
                Your name
                <input
                  name="name"
                  required
                  maxLength={120}
                  defaultValue={auth.profile?.display_name ?? ""}
                  autoComplete="name"
                />
              </label>
              <label>
                Discord (optional)
                <input name="discord" maxLength={120} placeholder="So the seller can reach you" autoComplete="off" />
              </label>
            </div>
            <label>
              Anything else? (optional)
              <textarea name="notes" maxLength={2500} rows={3} />
            </label>
            <ul className="mk-buy-safe">
              <li>You pay Gamers House on the next page, not the seller.</li>
              <li>
                The seller is paid only after you confirm it arrived, or {days} {days === 1 ? "day" : "days"} after
                delivery if you don&apos;t report a problem.
              </li>
              <li>Unpaid orders are cancelled after {hours} hours.</li>
            </ul>
            {err ? (
              <p className="err" role="alert">
                {err}
              </p>
            ) : null}
            <div className="mk-buy-acts">
              <button type="submit" className={btn("primary")} disabled={busy || !qtyOk}>
                {busy ? "Placing order…" : `Place order${qtyOk ? ` · ${money(total)}` : ""}`}
              </button>
              <button type="button" className={btn("ghost")} onClick={onClose} disabled={busy}>
                Cancel
              </button>
            </div>
          </form>
        )}
      </div>
    </Dialog>
  );
}
