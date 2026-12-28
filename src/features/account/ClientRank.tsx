"use client";
import type { ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { money } from "@/features/pricing/lib/money";
import { myClientStatus } from "@/lib/supabase/rpc/points";

// My orders → your rank and points (44). The rank comes from everything you paid (boosting and marketplace together),
// the points from confirmed orders. Boosting and marketplace points are kept apart. If the database update is missing,
// the old rewards box (the children) is shown instead.
const fmt = (n: number) => n.toLocaleString("en-US");
const worth = (pts: number, per1000: number) => money(+((pts / 1000) * per1000).toFixed(2));

export function ClientRank({ children }: { children?: ReactNode }) {
  const q = useQuery({ queryKey: ["client-status"], queryFn: myClientStatus, retry: false });
  const s = q.data;
  if (!s) return <>{children}</>;
  const pct = s.next_at ? Math.min(100, Math.round((100 * s.spend) / s.next_at)) : 100;
  return (
    <section className="rewards-box" aria-labelledby="cr-h">
      <h2 id="cr-h">
        Your rank: <b>{s.label}</b>
      </h2>
      <p>
        You have paid <b>{money(s.spend)}</b> in total (boosting and marketplace together). You earn <b>{s.rate} points</b> for every $1 on an order once
        it is confirmed.
        {s.next_label && s.next_at ? (
          <>
            {" "}
            <b>{money(+(s.next_at - s.spend).toFixed(2))}</b> more makes you <b>{s.next_label}</b>.
          </>
        ) : (
          " You are at the top rank."
        )}
      </p>
      <div className="pbar" role="progressbar" aria-label="Progress to the next rank" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct}>
        <i style={{ width: `${pct}%` }} />
      </div>
      <dl className="stack-f" style={{ margin: "12px 0" }}>
        <div>
          <dt className="muted">Boosting points</dt>
          <dd>
            <b>{fmt(s.boosting_points)}</b> · worth {worth(s.boosting_points, s.boosting_per_1000)}
          </dd>
        </div>
        <div>
          <dt className="muted">Marketplace points</dt>
          <dd>
            <b>{fmt(s.market_points)}</b> · worth {worth(s.market_points, s.market_per_1000)}
          </dd>
        </div>
      </dl>
      <p className="muted">
        1,000 boosting points = {money(s.boosting_per_1000)}, 1,000 marketplace points = {money(s.market_per_1000)}. You can use boosting points to pay part of an unpaid boosting order, before you pay for it. Marketplace points can&apos;t be spent yet. Points from an order are taken back if the order is refunded.
      </p>
      <ol className="ladder">
        {s.tiers.map((t) => (
          <li key={t.rank} className={s.spend >= t.min_spend ? "on" : undefined}>
            <b>{t.label}</b>
            <span>
              from {money(t.min_spend)} · {t.rate} points per $1
            </span>
            <em>{t.rank === s.rank ? "You are here" : s.spend >= t.min_spend ? "Reached" : "Locked"}</em>
          </li>
        ))}
      </ol>
      <p className="muted">
        More for higher ranks: special promotions from Gold, exclusive deals and priority support from Platinum, VIP-only offers at Diamond. We will announce
        these as they start.
      </p>
      {s.history.length ? (
        <details>
          <summary>Recent points</summary>
          <ul className="stack-f" style={{ listStyle: "none", padding: 0 }}>
            {s.history.map((h, i) => (
              <li key={i}>
                <b>{h.delta > 0 ? `+${fmt(h.delta)}` : fmt(h.delta)}</b> {h.pool === "market" ? "marketplace" : "boosting"} points
                {h.code ? ` · ${h.code}` : ""}
                {h.note ? ` · ${h.note}` : ""} · <small className="muted">{new Date(h.at).toLocaleDateString("en-GB")}</small>
              </li>
            ))}
          </ul>
        </details>
      ) : null}
    </section>
  );
}
