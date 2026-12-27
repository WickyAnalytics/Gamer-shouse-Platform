"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { boosterRankSet, boosterLegendaryShareSave, RANKS, type Rank } from "@/lib/supabase/rpc/ranks";
import { boosterSharesAdmin, boosterShareDefaultSave, boosterShareSet, type BoosterShares as Data } from "@/lib/supabase/rpc/money";

// Members → Jobs (40): how much of a paid boosting order goes to the booster. The database checks every save:
// the default needs Settings, a booster's own share needs Payouts or Teams.
export function BoosterShares() {
  const q = useQuery({ queryKey: ["booster-shares"], queryFn: boosterSharesAdmin, retry: false });
  if (!q.data) return q.error ? <p className="muted">Booster shares need database update 40 (supabase/40_booster_share_and_money.sql).</p> : null;
  const d = q.data;
  return (
    <section className="card stack-f booster-shares" aria-labelledby="bs-h">
      <h2 className="h3" id="bs-h">
        Booster share
      </h2>
      <p className="muted">
        The booster&apos;s part of what the customer paid. The rest stays with the site, and payment fees come out of the
        site&apos;s part. A change counts for orders paid from now on.
      </p>
      <ShareForm label="Default share (%)" name="Default" value={d.default_percent} can={d.can_edit_default} save={(n) => boosterShareDefaultSave(n!)} required />
      {d.legendary_percent != null ? (
        <ShareForm label="Legendary share (%)" name="Legendary" value={d.legendary_percent} can={d.can_edit_default} save={(n) => boosterLegendaryShareSave(n!)} required />
      ) : null}
      <p className="muted">
        Ranks: every booster starts as Pro. Pro and Elite get the default share, Legendary gets the Legendary share. An own share below
        beats the rank. Custom links are always 70% for the booster, whatever the rank.
      </p>
      {d.boosters.length ? (
        <div className="tbl-wrap">
          <table className="tbl">
            <caption className="sr-only">Own share per booster (empty = the default)</caption>
            <thead>
              <tr>
                <th scope="col">Booster</th>
                <th scope="col">Rank</th>
                <th scope="col">Own share (%)</th>
              </tr>
            </thead>
            <tbody>
              {d.boosters.map((b) => (
                <tr key={b.user_id}>
                  <td>{b.name}</td>
                  <td>
                    <RankSelect id={b.user_id} name={b.name} value={b.rank ?? "pro"} can={d.can_edit_boosters} />
                  </td>
                  <td>
                    <ShareForm label={`Own share for ${b.name} (empty = the default)`} name={b.name} value={b.percent} can={d.can_edit_boosters} save={(n) => boosterShareSet(b.user_id, n)} hideLabel />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : null}
    </section>
  );
}

function ShareForm({ label, name, value, can, save, required = false, hideLabel = false }: {
  label: string; name: string; value: number | null; can: boolean; save: (n: number | null) => Promise<Data>; required?: boolean; hideLabel?: boolean;
}) {
  const qc = useQueryClient();
  const [v, setV] = useState(value == null ? "" : String(value));
  if (!can)
    return (
      <p>
        {hideLabel ? null : `${label}: `}
        <b>{value == null ? "default" : `${value}%`}</b>
      </p>
    );
  return (
    <form
      className="row l"
      onSubmit={async (e) => {
        e.preventDefault();
        try {
          qc.setQueryData(["booster-shares"], await save(v.trim() === "" ? null : Number(v)));
          toast("Saved");
        } catch (er) {
          toast((er as Error).message, true);
        }
      }}
    >
      {hideLabel ? null : <span>{label}</span>}
      <input type="number" min={0} max={100} step="0.01" required={required} value={v} placeholder="default" aria-label={label}
        onChange={(e) => setV(e.target.value)} style={{ inlineSize: "7em" }} />
      <button className={btn("ghost sm")} aria-label={`Save ${name} share`}>
        Save
      </button>
    </form>
  );
}

function RankSelect({ id, name, value, can }: { id: string; name: string; value: Rank; can: boolean }) {
  const qc = useQueryClient();
  const label = RANKS.find((r) => r.value === value)?.label ?? "Pro";
  if (!can) return <b>{label}</b>;
  return (
    <select
      aria-label={`Rank for ${name}`}
      value={value}
      onChange={async (e) => {
        try {
          qc.setQueryData(["booster-shares"], await boosterRankSet(id, e.target.value as Rank));
          toast("Rank saved");
        } catch (er) {
          toast((er as Error).message, true);
        }
      }}
    >
      {RANKS.map((r) => (
        <option key={r.value} value={r.value}>
          {r.label}
        </option>
      ))}
    </select>
  );
}
