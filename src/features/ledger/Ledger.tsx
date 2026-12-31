"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { can, useAuth } from "@/features/auth/store";
import { money } from "@/features/pricing/lib/money";
import { POLL, pollEvery } from "@/lib/poll";
import {
  commissionSave,
  ledgerAdmin,
  ledgerBackfill,
  myEarnings,
  type LedgerKind,
  type LedgerRow,
} from "@/lib/supabase/rpc/ledger";

// The money ledger screens (32_ledger.sql, Phase 7). The database books every entry; these screens only read it.
export const earningsKey = (uid: string) => ["earnings", uid] as const;
export const ledgerKey = (user?: string | null) => ["ledger-admin", user ?? "all"] as const;

const KIND: Record<LedgerKind, string> = {
  earning: "Earned",
  commission: "House commission",
  payout: "Paid out",
  reversal: "Reversed",
  refund: "Partial refund to customer",
};
const signed = (n: number) => `${n < 0 ? "−" : n > 0 ? "+" : ""}${money(Math.abs(n))}`;
const when = (t: string) => new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" });

function Entries({ rows, staff }: { rows: LedgerRow[]; staff?: boolean }) {
  if (!rows.length) return <p className="muted">Nothing here yet.</p>;
  return (
    <div className="tbl-wrap">
      <table className="tbl ledger-tbl">
        <caption className="sr-only">Ledger entries</caption>
        <thead>
          <tr>
            <th scope="col">When</th>
            <th scope="col">{staff ? "Order" : "Job"}</th>
            <th scope="col">What</th>
            <th scope="col">Amount</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.id} data-kind={r.kind}>
              <td>{when(r.at)}</td>
              <td>
                {staff ? (r.order_code ?? r.job) : r.job}
                {staff && r.account === "house" ? <small className="muted"> · house</small> : null}
              </td>
              <td>
                {KIND[r.kind]}
                {r.note ? <small className="muted"> · {r.note}</small> : null}
              </td>
              <td className={r.amount < 0 ? "neg" : "pos"}>{signed(r.amount)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/** A booster's own balance and entries (the "My earnings" tab of the Jobs page). */
export function MyEarningsPanel() {
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const q = useQuery({
    queryKey: earningsKey(uid),
    queryFn: () => myEarnings(100),
    refetchInterval: pollEvery(POLL.jobs),
    retry: false,
  });
  if (q.error)
    return (
      <p className="err" role="alert">
        {(q.error as Error).message.includes("my_earnings")
          ? "Earnings aren’t switched on yet."
          : (q.error as Error).message}
      </p>
    );
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const d = q.data;
  return (
    <div className="ledger">
      <ul className="ledger-stats" aria-label="Your totals">
        {d.waiting === undefined ? (
          <li>
            <small>Balance (owed to you)</small>
            <b data-balance>{money(d.balance)}</b>
          </li>
        ) : (
          <>
            <li>
              <small>Waiting (not payable yet)</small>
              <b data-waiting>{money(d.waiting)}</b>
            </li>
            <li>
              <small>Ready to be paid</small>
              <b data-ready>{money(d.ready ?? 0)}</b>
            </li>
          </>
        )}
        <li>
          <small>Paid to you</small>
          <b data-paid>{money(d.paid)}</b>
        </li>
      </ul>
      <p className="muted">
        Earned so far: <b>{money(d.earned)}</b>. Every finished and checked job adds an entry, and a payout entry when
        an admin pays you. Waiting money becomes ready once the client confirms and no report or refund is open.{" "}
        {d.balance < 0 ? <>Your balance is {signed(d.balance)}: it comes off your next payout. </> : null}
        Entries are never edited: a mistake is cancelled by a new “Reversed” line.
      </p>
      <Entries rows={d.entries} />
    </div>
  );
}

/** Staff: balances per booster, the house commission, entries, the commission setting. */
export function LedgerAdminPanel() {
  const auth = useAuth();
  const qc = useQueryClient();
  const [who, setWho] = useState<string | null>(null);
  const q = useQuery({ queryKey: ledgerKey(who), queryFn: () => ledgerAdmin(who, 200), retry: false });
  const [busy, setBusy] = useState(false);
  const reload = () => qc.invalidateQueries({ queryKey: ["ledger-admin"] });
  if (q.error)
    return (
      <p className="err" role="alert">
        {(q.error as Error).message}
      </p>
    );
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const d = q.data;
  const act = async (fn: () => Promise<unknown>, ok: (v: unknown) => string) => {
    setBusy(true);
    try {
      toast(ok(await fn()));
      await reload();
    } catch (e) {
      toast((e as Error).message, true);
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="ledger">
      <ul className="ledger-stats" aria-label="Totals">
        <li>
          <small>Owed to boosters</small>
          <b data-owed>{money(d.owed)}</b>
        </li>
        <li>
          <small>House commission kept, minus partial refunds</small>
          <b data-house>{money(d.house)}</b>
        </li>
        <li>
          <small>Commission on new orders</small>
          <b>{d.commission_percent}%</b>
        </li>
      </ul>
      <p className="muted">
        The ledger only records. It never pays anyone and it never changes who gets paid: payouts are still recorded on
        the order, by an admin, after the buyer confirms. A refund after a payout leaves the booster with a negative
        balance.
      </p>
      {can(auth, "settings") ? (
        <form
          className="row"
          onSubmit={(e) => {
            e.preventDefault();
            const v = Number((e.currentTarget.elements.namedItem("pct") as HTMLInputElement).value);
            void act(
              () => commissionSave(v),
              () => "Commission saved. It applies to orders completed from now on",
            );
          }}
        >
          <label htmlFor="lg-pct">Commission the house keeps on each order (%)</label>
          <input
            id="lg-pct"
            name="pct"
            type="number"
            min={0}
            max={100}
            step="0.5"
            defaultValue={d.commission_percent}
          />
          <button className={btn("ghost sm")} disabled={busy}>
            Save
          </button>
        </form>
      ) : null}
      {auth.isPlatform ? (
        <p>
          <button
            type="button"
            className={btn("ghost sm")}
            disabled={busy}
            onClick={() => {
              if (
                !window.confirm(
                  "Book the earning of older completed orders that have no entry yet? Only ledger lines are written. No money moves.",
                )
              )
                return;
              void act(ledgerBackfill, (n) => `${n} older order${n === 1 ? "" : "s"} booked`);
            }}
          >
            Book older orders
          </button>
        </p>
      ) : null}
      <h2>Boosters</h2>
      {d.boosters.length === 0 ? (
        <p className="muted">No entries yet. The first one appears when an order is completed.</p>
      ) : (
        <div className="tbl-wrap">
          <table className="tbl ledger-tbl">
            <caption className="sr-only">Balances per booster</caption>
            <thead>
              <tr>
                <th scope="col">Booster</th>
                <th scope="col">Earned</th>
                <th scope="col">Paid</th>
                <th scope="col">Balance</th>
              </tr>
            </thead>
            <tbody>
              {d.boosters.map((b) => (
                <tr key={b.user_id} data-booster={b.name}>
                  <td>
                    <button
                      type="button"
                      className="link"
                      aria-pressed={who === b.user_id}
                      onClick={() => setWho(who === b.user_id ? null : b.user_id)}
                    >
                      {b.name}
                    </button>
                  </td>
                  <td>{money(b.earned)}</td>
                  <td>{money(b.paid)}</td>
                  <td className={b.balance < 0 ? "neg" : ""}>{signed(b.balance)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <h2>{who ? "Entries for the selected booster" : "Latest entries"}</h2>
      <Entries rows={d.entries} staff />
    </div>
  );
}
