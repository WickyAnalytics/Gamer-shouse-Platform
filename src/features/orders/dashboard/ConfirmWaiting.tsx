"use client";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { adminConfirmForBuyerBulk, confirmWaiting } from "@/lib/supabase/rpc/money";
import { money } from "@/features/pricing/lib/money";
import { fmt } from "../types";

// 40: confirm several checked orders for their buyers at once. One reason for all, one Discord message.
export function ConfirmWaiting({ onClose, onDone }: { onClose: () => void; onDone: () => Promise<unknown> }) {
  const q = useQuery({ queryKey: ["confirm-waiting"], queryFn: confirmWaiting, retry: false, gcTime: 0 });
  const [picked, setPicked] = useState<string[]>([]);
  const [why, setWhy] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const rows = q.data ?? [];
  return (
    <Dialog open onOpenChange={(o) => (o ? null : onClose())} title="Confirm for buyers"
      description="Checked orders the buyer has not confirmed and that are not paid out. Tick the ones you want to confirm.">
      {q.isPending ? <p className="muted" aria-busy="true">Loading…</p> : null}
      {q.error ? <p className="err" role="alert">{(q.error as Error).message}</p> : null}
      {q.data && !rows.length ? <p className="muted">No orders are waiting.</p> : null}
      {rows.length ? (
        <form
          className="stack-f"
          onSubmit={async (e) => {
            e.preventDefault();
            if (!picked.length) return setErr("Tick at least one order.");
            if (why.trim().length < 3) return setErr("Write why you confirm for the buyers.");
            setBusy(true);
            setErr("");
            try {
              await adminConfirmForBuyerBulk(picked, why.trim());
              toast(`${picked.length} order(s) confirmed`);
              await onDone();
              onClose();
            } catch (er) {
              setErr((er as Error).message);
              setBusy(false);
            }
          }}
        >
          <label className="row l">
            <input type="checkbox" checked={picked.length === rows.length}
              onChange={(e) => setPicked(e.target.checked ? rows.map((r) => r.id) : [])} />
            <b>All {rows.length}</b>
          </label>
          <ul className="stack-f" style={{ maxBlockSize: "40vh", overflow: "auto", listStyle: "none", padding: 0, margin: 0 }}>
            {rows.map((r) => (
              <li key={r.id}>
                <label className="row l">
                  <input type="checkbox" checked={picked.includes(r.id)}
                    onChange={(e) => setPicked(e.target.checked ? [...picked, r.id] : picked.filter((x) => x !== r.id))} />
                  <span>
                    <b>{r.code}</b> · {fmt(r.completed_at)} · {money(r.total)}
                  </span>
                </label>
              </li>
            ))}
          </ul>
          <label>
            Why (saved in every order&apos;s history)
            <input value={why} maxLength={300} onChange={(e) => setWhy(e.target.value)} />
          </label>
          {err ? <p className="err" role="alert">{err}</p> : null}
          <button className={btn("primary sm")} disabled={busy}>
            Confirm {picked.length || ""} for buyers
          </button>
        </form>
      ) : null}
    </Dialog>
  );
}
