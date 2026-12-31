"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { withOwnReason } from "@/features/orders/own-reason";
import { Files, type Pick } from "@/features/orders/dashboard/Closeout";
import { fmt } from "@/features/orders/types";
import { money } from "@/features/pricing/lib/money";
import { supabase } from "@/lib/supabase/client";
import { uploadProof } from "@/lib/supabase/storage";
import { payBooster, payoutList, type PayBooster } from "@/lib/supabase/rpc/payouts";

// 51: the payment list. One card per booster with every order that can be paid now; the admin sends the money once and records
// it with one screenshot. The database picks the orders, works out the amounts and checks everything again.
const usd = (n: number) => money(+n.toFixed(2));
const jobs = (n: number) => `${n} order${n === 1 ? "" : "s"}`;

export function PaymentList() {
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["payout-list", uid], queryFn: payoutList, retry: false });
  if (q.isError)
    return (
      <p className="err" role="alert">
        {q.error.message}
      </p>
    );
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const ready = q.data.boosters.filter((b) => b.orders.length),
    waiting = q.data.boosters.filter((b) => !b.orders.length);
  // the lists of the Orders desk and the ledger change too: they are read again when they open
  const reload = () =>
    Promise.all([
      q.refetch(),
      qc.invalidateQueries({ queryKey: ["orders"] }),
      qc.invalidateQueries({ queryKey: ["ledger-admin"] }),
    ]);
  return (
    <div className="ledger pay-list">
      <ul className="ledger-stats" aria-label="Totals">
        <li>
          <small>To pay now</small>
          <b data-pay-total>{usd(ready.reduce((t, b) => t + +(b.total ?? 0), 0))}</b>
        </li>
        <li>
          <small>Boosters to pay</small>
          <b>{ready.length}</b>
        </li>
      </ul>
      {ready.length ? (
        ready.map((b) => <BoosterPay key={b.user_id} b={b} reload={reload} />)
      ) : (
        <EmptyState
          title="Nobody to pay right now"
          text="A booster shows here when the proof is checked and the client confirmed the order, or the protection time is over."
        />
      )}
      {waiting.length ? (
        <>
          <h2>Not ready yet</h2>
          <ul>
            {waiting.map((b) => (
              <li key={b.user_id} data-pay-waiting={b.user_id}>
                <b>{b.name}</b>: {jobs(b.waiting)}, {usd(+b.waiting_total)}
              </li>
            ))}
          </ul>
          <p className="muted">The client has not confirmed yet, or there is an open report or refund.</p>
        </>
      ) : null}
      <h2>Payments sent</h2>
      {q.data.recent.length ? (
        <div className="tbl-wrap" tabIndex={0} role="region" aria-label="Payments sent">
          <table className="tbl">
            <thead>
              <tr>
                {["Payment", "Booster", "Orders", "Amount", "Sent"].map((h) => (
                  <th key={h} scope="col">
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {q.data.recent.map((p) => (
                <tr key={p.id} data-payment={p.code}>
                  <td>{p.code}</td>
                  <td>{p.name}</td>
                  <td>{p.orders}</td>
                  <td>{usd(+p.amount)}</td>
                  <td>
                    {fmt(p.at)}
                    <small className="muted">{[p.by, p.method, p.note].filter(Boolean).map((x) => ` · ${x}`)}</small>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="muted">None yet.</p>
      )}
    </div>
  );
}

function BoosterPay({ b, reload }: { b: PayBooster; reload: () => Promise<unknown> }) {
  // everything is ticked but the admin's own work; the person takes out what they don't pay today
  const [off, setOff] = useState<ReadonlySet<string>>(() => new Set(b.orders.filter((o) => o.own).map((o) => o.id)));
  const [pick, setPick] = useState<Pick>({ files: [], urls: [] });
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const chosen = b.orders.filter((o) => !off.has(o.id));
  const total = Math.round(chosen.reduce((t, o) => t + +o.amount, 0) * 100) / 100;
  const id = `pay-${b.user_id}`;
  const pay = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    const text = (k: string) => String(f.get(k) ?? "").trim();
    if (!chosen.length) return setErr("Tick at least one order.");
    if (!pick.files.length) return setErr("Add a screenshot of the payment first.");
    if (!confirm(`Did you send ${usd(total)} to ${b.name} for ${jobs(chosen.length)}? This records the payment.`))
      return;
    setBusy(true);
    setErr("");
    try {
      const paths: string[] = [];
      for (const x of pick.files) paths.push(await uploadProof(supabase(), x, chosen[0]!.id, "payout"));
      const r = await withOwnReason((why) =>
        payBooster({
          user: b.user_id,
          orders: chosen.map((o) => o.id),
          total,
          paths,
          method: text("method"),
          note: why ?? text("note"),
        }),
      );
      toast(`${r.code}: ${usd(+r.amount)} to ${b.name}. The booster was told.`);
      setPick({ files: [], urls: [] });
    } catch (er) {
      setErr((er as Error).message);
    }
    await reload();
    setBusy(false);
  };
  return (
    <form className="ah-panel pay-card" data-pay={b.user_id} aria-labelledby={id} onSubmit={pay}>
      <div className="job-top">
        <h2 id={id}>{b.name}</h2>
        <b className="pay-sum" data-pay-sum>
          {usd(total)}
        </b>
      </div>
      <ul className="pay-orders">
        {b.orders.map((o) => (
          <li key={o.id}>
            <label className="ck">
              <input
                type="checkbox"
                checked={!off.has(o.id)}
                onChange={(e) => {
                  const n = new Set(off);
                  if (e.target.checked) n.delete(o.id);
                  else n.add(o.id);
                  setOff(n);
                }}
              />
              <span>
                <b>{o.code}</b> {o.service || "Custom request"}
                <small className="muted">
                  {" "}
                  · {o.game || "No game"}
                  {o.completed_at ? <> · done {fmt(o.completed_at)}</> : null}
                </small>
                {o.own ? (
                  <small className="job-why"> This is your own work or order: another admin should pay it.</small>
                ) : null}
              </span>
              <b>{usd(+o.amount)}</b>
            </label>
          </li>
        ))}
      </ul>
      {b.waiting ? (
        <p className="muted">
          {jobs(b.waiting)} more ({usd(+b.waiting_total)}) can&apos;t be paid yet.
        </p>
      ) : null}
      <Files id={`${id}-files`} label="Screenshot of the payment (required)" pick={pick} set={setPick} />
      <div className="two">
        <label>
          Paid with (optional)
          <input name="method" maxLength={80} placeholder="InstaPay, PayPal, bank…" />
        </label>
        <label>
          Note (optional)
          <input name="note" maxLength={900} placeholder="Transaction number" />
        </label>
      </div>
      <p className="err" role="alert">
        {err}
      </p>
      <button className={btn("primary")} disabled={busy || !chosen.length}>
        {busy ? "Saving…" : `Record ${usd(total)} for ${jobs(chosen.length)}`}
      </button>
    </form>
  );
}
