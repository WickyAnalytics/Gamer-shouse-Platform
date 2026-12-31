"use client";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { adminAttachOrder } from "@/lib/supabase/rpc/orders";
import type { Order } from "./lib";

/** A guest lost the private link of their order (47): an admin with the Orders permission checks it is theirs, then gives
 *  the order to their account. The database checks the account and writes the reason in the order history. */
export function AttachOrder({ o, onDone }: { o: Pick<Order, "id" | "code" | "email">; onDone: () => unknown }) {
  const [email, setEmail] = useState(o.email ?? "");
  const [why, setWhy] = useState("");
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const save = async () => {
    setErr("");
    if (!email.trim()) return setErr("Write the e-mail of the buyer’s account.");
    if (why.trim().length < 5) return setErr("Write how you checked that the order is theirs.");
    if (!window.confirm(`Give order ${o.code} to the account ${email.trim()}? Only that account can then act as the buyer.`))
      return;
    setBusy(true);
    try {
      await adminAttachOrder(o.id, email.trim(), why.trim());
      toast("The order is in the buyer’s account now");
      await onDone();
    } catch (e) {
      setErr((e as Error).message);
      setBusy(false);
    }
  };
  return (
    <details className="card-sub" data-attach={o.code}>
      <summary>Guest order: the buyer lost their private link?</summary>
      <p className="muted small">
        If the buyer signs in with the e-mail on the order, they can add it themselves. Otherwise check that it is theirs
        (payment receipt, Discord account) and give it to their account here.
      </p>
      <div className="two">
        <label>
          E-mail of the buyer&apos;s account
          <input type="email" value={email} maxLength={160} onChange={(e) => setEmail(e.target.value)} />
        </label>
        <label>
          How did you check it is theirs?
          <input value={why} maxLength={500} onChange={(e) => setWhy(e.target.value)} placeholder="Sent the payment receipt" />
        </label>
      </div>
      <p className="err" role="alert">
        {err}
      </p>
      <button type="button" className={btn("ghost sm")} disabled={busy} onClick={() => void save()}>
        Add to the buyer&apos;s account
      </button>
    </details>
  );
}
