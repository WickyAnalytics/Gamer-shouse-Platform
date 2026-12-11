"use client";
import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import * as M from "@/lib/supabase/rpc/market";
import type { MySeller } from "@/lib/supabase/rpc/market";

// Shop name (what buyers see next to each offer) and where the house sends the seller's money. Payout details are
// private: only the seller and admins with the Payouts permission can read them.

export function SellerShop({ me, disabled }: { me: MySeller; disabled: boolean }) {
  const qc = useQueryClient();
  const s = me.seller!;
  const [busy, setBusy] = useState(false);
  return (
    <form
      className="sell-card stack-f sell-form sell-shop"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        setBusy(true);
        try {
          await M.saveSellerProfile(
            String(f.get("name") || ""),
            String(f.get("method") || ""),
            String(f.get("details") || ""),
          );
          toast("Saved");
          await qc.invalidateQueries({ queryKey: ["my-seller"] });
        } catch (err) {
          toast(M.marketFriendly(err), true);
        } finally {
          setBusy(false);
        }
      }}
    >
      <label>
        Shop name <small className="muted">(buyers see it on your offers)</small>
        <input name="name" defaultValue={s.display_name} required minLength={2} maxLength={40} disabled={disabled} />
      </label>
      <fieldset>
        <legend>Where we pay you</legend>
        <label>
          Method
          <input
            name="method"
            defaultValue={s.payout_method ?? ""}
            maxLength={40}
            placeholder="PayPal, bank transfer, USDT…"
            disabled={disabled}
          />
        </label>
        <label>
          Details
          <textarea
            name="details"
            rows={2}
            maxLength={500}
            defaultValue={s.payout_details ?? ""}
            placeholder="PayPal e-mail, IBAN, or wallet address and network"
            disabled={disabled}
          />
        </label>
        <p className="muted">Only you and the admins who send payouts can see this.</p>
      </fieldset>
      <p className="muted">
        How you get paid: a sale is on hold until the buyer confirms delivery, or until {me.protection_days} days after
        you mark it delivered with no dispute. Then it is ready to pay, and the team sends it with the method above.
      </p>
      <button className={btn("primary sm")} disabled={busy || disabled}>
        Save
      </button>
    </form>
  );
}
