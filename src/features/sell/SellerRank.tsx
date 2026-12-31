import { RANK_NAME, type MySeller, type SellerRankRow } from "@/lib/supabase/rpc/market";
import { money } from "./lib";

// 53: the seller's rank, how far the next one is, and what every rank costs.
export const feeText = (r: { fee_percent: number; fee_fixed: number }) => `${+r.fee_percent}% + ${money(r.fee_fixed)}`;

export function RankLadder({ ranks, now }: { ranks: SellerRankRow[]; now?: { rank: string; sales_60: number } }) {
  return (
    <ol className="ladder">
      {ranks.map((r) => (
        <li key={r.rank} className={now && +now.sales_60 >= +r.min_sales ? "on" : undefined}>
          <b>{RANK_NAME[r.rank]}</b>
          <span>
            from {money(r.min_sales)} · {+r.commission_percent}% commission · {feeText(r)} per payout
          </span>
          {now ? (
            <em>{r.rank === now.rank ? "You are here" : +now.sales_60 >= +r.min_sales ? "Reached" : "Locked"}</em>
          ) : null}
        </li>
      ))}
    </ol>
  );
}

export function SellerRank({ me }: { me: MySeller }) {
  const now = me.seller?.rank,
    ranks = me.ranks;
  if (!now || !ranks) return null;
  const next = ranks.find((r) => +r.min_sales > +now.sales_60);
  const pct = next ? Math.min(100, Math.floor((100 * +now.sales_60) / +next.min_sales)) : 100;
  return (
    <section className="rewards-box" aria-labelledby="sr-h" data-seller-rank={now.rank}>
      <h2 id="sr-h">
        Your seller rank: <b>{RANK_NAME[now.rank]}</b>
      </h2>
      <p>
        You completed <b>{money(now.sales_60)}</b> of sales in the last 60 days.{" "}
        {next ? (
          <>
            <b>{money(+(+next.min_sales - +now.sales_60).toFixed(2))}</b> more makes you <b>{RANK_NAME[next.rank]}</b>.
          </>
        ) : (
          "You are at the top rank."
        )}
      </p>
      <div
        className="pbar"
        role="progressbar"
        aria-label="Progress to the next rank"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={pct}
      >
        <i style={{ width: `${pct}%` }} />
      </div>
      <details>
        <summary>All ranks and what they cost</summary>
        <RankLadder ranks={ranks} now={now} />
        <p className="muted">
          Your rank moves up and down by itself. The commission is fixed when a buyer orders; the payout fee is taken
          from each payout, by your rank on that day.
        </p>
      </details>
      {me.seller?.own_commission ? (
        <p className="muted">
          You have your own commission of {+me.seller.commission_percent}%, whatever your rank is.
        </p>
      ) : null}
    </section>
  );
}
