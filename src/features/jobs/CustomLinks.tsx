"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing/lib/money";
import { routes } from "@/lib/routes";
import { withBase } from "@/lib/url";
import { customOfferCancel, customOfferCreate, customOffersMine, myBoosterRank, rankLabel, type MyOffer } from "@/lib/supabase/rpc/ranks";

// Jobs → Custom links (43): the booster makes a service with their own price and sends the client a link.
// The split is fixed by the site: 70% to the booster, 30% to the site (the form shows it before the booster saves).
const linkOf = (token: string) => `${window.location.origin}${withBase(routes.offer(token))}`;
const STATE: Record<MyOffer["status"], string> = { open: "Waiting for the client", taken: "Ordered", cancelled: "Cancelled", expired: "Expired" };

export function CustomLinks() {
  const qc = useQueryClient();
  const rank = useQuery({ queryKey: ["my-rank"], queryFn: myBoosterRank, retry: false });
  const list = useQuery({ queryKey: ["my-offers"], queryFn: customOffersMine, retry: false });
  const cut = rank.data?.custom_percent ?? 70;
  const [title, setTitle] = useState("");
  const [desc, setDesc] = useState("");
  const [game, setGame] = useState("");
  const [price, setPrice] = useState("");
  const [busy, setBusy] = useState(false);
  const p = Number(price);
  const valid = Number.isFinite(p) && p >= 1 && p <= 5000;
  const refresh = () => qc.invalidateQueries({ queryKey: ["my-offers"] });
  if (list.error) return <p className="muted">Custom links need database update 43 (supabase/43_ranks_and_custom_links.sql).</p>;
  return (
    <div className="stack-f custom-links">
      {rank.data ? (
        <p className="card">
          Your rank: <b>{rankLabel(rank.data.rank)}</b>. Normal orders pay you {rank.data.percent}% of what the customer paid. Custom links pay{" "}
          {cut}% for every rank.
        </p>
      ) : null}
      <form
        className="card stack-f"
        onSubmit={async (e) => {
          e.preventDefault();
          if (!valid) return;
          setBusy(true);
          try {
            const r = await customOfferCreate(title, desc, game, p);
            await navigator.clipboard?.writeText(linkOf(r.token)).catch(() => undefined);
            toast("Link made and copied. It works once, for 7 days.");
            setTitle("");
            setDesc("");
            setGame("");
            setPrice("");
            await refresh();
          } catch (er) {
            toast((er as Error).message, true);
          } finally {
            setBusy(false);
          }
        }}
      >
        <h2 className="h3">Make a custom link</h2>
        <label>
          What you will do
          <input value={title} onChange={(e) => setTitle(e.target.value)} required minLength={3} maxLength={120} placeholder="e.g. Two raids and a mount" />
        </label>
        <label>
          Game (optional)
          <input value={game} onChange={(e) => setGame(e.target.value)} maxLength={120} />
        </label>
        <label>
          Details for the client (optional)
          <textarea value={desc} onChange={(e) => setDesc(e.target.value)} maxLength={2000} rows={3} />
        </label>
        <label>
          Price the client pays (USD)
          <input type="number" inputMode="decimal" min={1} max={5000} step="0.01" value={price} onChange={(e) => setPrice(e.target.value)} required />
        </label>
        <p className="cut" aria-live="polite">
          {valid ? (
            <>
              Client pays <b>{money(p)}</b> · site keeps <b>{money((p * (100 - cut)) / 100)}</b> ({100 - cut}%) · you receive{" "}
              <b>{money((p * cut) / 100)}</b> ({cut}%)
            </>
          ) : (
            <span className="muted">Enter a price from $1 to $5000 to see your part.</span>
          )}
        </p>
        <div>
          <button className={btn("primary")} disabled={busy || !valid}>
            Make link
          </button>
        </div>
        <p className="muted">The client pays first, on the site, like any order. The job starts when the payment is confirmed.</p>
      </form>
      <h2 className="h3">Your links</h2>
      {list.data?.length ? (
        <ul className="stack-f" style={{ listStyle: "none", padding: 0 }}>
          {list.data.map((o) => (
            <li key={o.id} className="card row l" style={{ justifyContent: "space-between", flexWrap: "wrap", gap: 12 }}>
              <span>
                <b>{o.title}</b> · {money(o.price)}
                <br />
                <small className="muted">
                  {STATE[o.status]}
                  {o.order_code ? ` · order ${o.order_code}${o.payment_status === "paid" ? " (paid)" : " (not paid yet)"}` : ""}
                </small>
              </span>
              {o.status === "open" ? (
                <span className="row l" style={{ gap: 8 }}>
                  <button
                    type="button"
                    className={btn("ghost sm")}
                    onClick={() =>
                      navigator.clipboard.writeText(linkOf(o.token)).then(
                        () => toast("Link copied"),
                        () => toast("Could not copy. Select the link by hand.", true),
                      )
                    }
                  >
                    Copy link
                  </button>
                  <button
                    type="button"
                    className={btn("ghost sm")}
                    onClick={async () => {
                      try {
                        await customOfferCancel(o.id);
                        await refresh();
                      } catch (er) {
                        toast((er as Error).message, true);
                      }
                    }}
                  >
                    Cancel
                  </button>
                </span>
              ) : null}
            </li>
          ))}
        </ul>
      ) : (
        <p className="muted">{list.isPending ? "Loading…" : "No links yet."}</p>
      )}
    </div>
  );
}
