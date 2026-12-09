"use client";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing/lib/money";
import { paymentStart, type PayConfig } from "@/lib/supabase/rpc/payments";
import { paymentCheckout } from "@/lib/supabase/edge";
import { PayMark, payMethods } from "./PayChips";

export type PayButtonsConfig = PayConfig & { test?: boolean; paypal_note?: string | null; crypto_note?: string | null };

/** "Pay with PayPal or card" / "Pay with crypto" (legacy render.payButtons + app.js data-pay click). The database
 *  decides the amount and whether the order can be paid; the browser only opens the provider's page. */
export function PayButtons({ cfg, code, amount }: { cfg: PayButtonsConfig | null | undefined; code: string; amount?: number | string | null }) {
  const [busy, setBusy] = useState<null | "paypal" | "crypto">(null);
  const m = payMethods(cfg);
  if (!cfg || !m.length) return null;
  const start = async (k: "paypal" | "crypto") => {
    setBusy(k);
    try {
      const s = await paymentStart(code, k);
      window.location.assign(await paymentCheckout(s.payment, s.ticket));
    } catch (er) {
      toast((er as Error).message || "The payment could not start", true);
      setBusy(null);
    }
  };
  return (
    <div className="pay-btns" role="group" aria-label="Pay online">
      {m.map((k) => (
        <button key={k} type="button" className={btn(`${k === "paypal" ? "primary" : "ghost"}`, "pay-btn")} data-pay={k} data-code={code} disabled={!!busy} onClick={() => void start(k)}>
          {busy === k ? (
            "Opening the secure payment page…"
          ) : (
            <>
              <PayMark k={k} /> {k === "paypal" ? "Pay with PayPal or card" : "Pay with crypto"}
              {amount ? ` · ${money(+amount)}` : ""}
            </>
          )}
        </button>
      ))}
      {cfg.test ? <p className="pay-test">Test mode: no real money is taken.</p> : null}
      {m.includes("paypal") && cfg.paypal_note ? <p className="muted small">{cfg.paypal_note}</p> : null}
      {m.includes("crypto") && cfg.crypto_note ? <p className="muted small">{cfg.crypto_note}</p> : null}
    </div>
  );
}
