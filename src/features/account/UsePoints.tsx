"use client";
import { useEffect, useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing/lib/money";
import { orderPointsQuote, orderPointsRelease, orderUsePoints, type PointsQuote } from "@/lib/supabase/rpc/points";

// "Use your points" on an unpaid boosting order (45). The server decides everything: the balance, the 50% cap, whether a payment
// already started. Shows nothing for guests, for other kinds of orders, or if the database update is missing.
// onTotal tells the page the new amount to pay so the pay button shows it.
export function UsePoints({ code, onTotal }: { code: string; onTotal?: (total: number) => void }) {
  const [q, setQ] = useState<PointsQuote | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let live = true;
    orderPointsQuote(code).then(
      (r) => live && setQ(r),
      () => {},
    );
    return () => {
      live = false;
    };
  }, [code]);
  if (!q || (!q.can_use && !q.can_release)) return null;
  const run = async (f: () => Promise<PointsQuote>) => {
    setBusy(true);
    try {
      const r = await f();
      setQ(r);
      onTotal?.(Number(r.total));
    } catch (er) {
      toast((er as Error).message || "That did not work", true);
    }
    setBusy(false);
  };
  const fmt = (n: number) => n.toLocaleString("en-US");
  return (
    <section className="use-points" aria-label="Use your points">
      {q.used_points > 0 ? (
        <>
          <p>
            You are using <b>{fmt(q.used_points)} points</b> ({money(Number(q.used_value))} off). You pay <b>{money(Number(q.total))}</b>.
          </p>
          {q.can_release ? (
            <button type="button" className={btn("ghost sm")} disabled={busy} onClick={() => void run(() => orderPointsRelease(code))}>
              Take my points back
            </button>
          ) : null}
        </>
      ) : (
        <>
          <p>
            You have <b>{fmt(q.balance)} boosting points</b>. Use up to <b>{fmt(q.max_points)}</b> of them now to save <b>{money(Number(q.max_value))}</b>
            {" "}(points can pay up to {q.max_percent}% of an order).
          </p>
          <button type="button" className={btn("ghost sm")} disabled={busy} onClick={() => void run(() => orderUsePoints(code, q.max_points))}>
            Use {fmt(q.max_points)} points
          </button>
        </>
      )}
    </section>
  );
}
