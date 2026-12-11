"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { supabase } from "@/lib/supabase/client";
import { marketCategories, marketGames } from "@/lib/supabase/table-reads";
import * as M from "@/lib/supabase/rpc/market";
import type { MarketCategory, MarketGame, MyListing, MySeller } from "@/lib/supabase/rpc/market";
import { DELIVERY_CHOICES, REGIONS, money, sellerGets } from "./lib";

// The seller's offers: list, add, edit, pause, remove. The seller sets the price; the house only runs the games and
// categories. An offer an admin hid stays hidden until an admin shows it again (the database keeps that rule).

const KEY = ["my-seller"];
const STATUS: Record<MyListing["status"], [string, string]> = {
  active: ["Live", "is-p2"],
  paused: ["Paused", "is-lv"],
  hidden: ["Hidden by an admin", "is-hot"],
};

export function SellerOffers({ me, disabled }: { me: MySeller; disabled: boolean }) {
  const qc = useQueryClient();
  const [edit, setEdit] = useState<Partial<MyListing> | null>(null);
  const reload = () => qc.invalidateQueries({ queryKey: KEY });
  const pct = +(me.seller?.commission_percent ?? 0);
  const quick = async (l: MyListing, patch: Partial<M.ListingInput>, ok: string) => {
    try {
      await M.saveListing({ ...toInput(l), ...patch });
      toast(ok);
      await reload();
    } catch (e) {
      toast(M.marketFriendly(e), true);
    }
  };
  return (
    <>
      <div className="row l sell-bar">
        <button
          type="button"
          className={btn("primary sm")}
          disabled={disabled}
          onClick={() => setEdit({ status: "active", min_qty: 1, stock: 1 })}
        >
          + New offer
        </button>
        <small className="muted">You receive the price minus {pct}% commission, after the buyer confirms.</small>
      </div>
      {!me.listings.length ? (
        <div className="mem-empty">
          <b>No offers yet</b>
          <p className="muted">Add your first offer: pick the game and category, then set your price and stock.</p>
        </div>
      ) : (
        <ul className="sell-offers">
          {me.listings.map((l) => (
            <li key={l.id} className="sell-offer" data-offer={l.id}>
              <div className="sell-offer-main">
                <small className="ah-caps">
                  {l.game_name} · {l.category}
                </small>
                <b>{l.title}</b>
                <small className="muted">
                  {l.stock} in stock · min {l.min_qty}
                  {l.max_qty ? ` · max ${l.max_qty}` : ""}
                  {l.region ? ` · ${l.region}` : ""}
                  {l.delivery_minutes ? ` · delivers in ${M.deliveryText(l.delivery_minutes)}` : ""}
                </small>
                {l.status === "hidden" && l.hidden_reason ? (
                  <small className="err">Hidden: {l.hidden_reason}</small>
                ) : null}
              </div>
              <div className="sell-offer-price">
                <b>{money(l.price)}</b>
                <small className="muted">per {l.unit || "unit"}</small>
              </div>
              <span className={`ah-px ${STATUS[l.status][1]}`}>
                {l.status === "active" && l.stock === 0 ? "Sold out" : STATUS[l.status][0]}
              </span>
              <div className="sell-offer-acts">
                <button type="button" className={btn("ghost sm")} disabled={disabled} onClick={() => setEdit(l)}>
                  Edit
                </button>
                {l.status !== "hidden" ? (
                  <button
                    type="button"
                    className={btn("ghost sm")}
                    disabled={disabled}
                    onClick={() =>
                      void quick(
                        l,
                        { status: l.status === "active" ? "paused" : "active" },
                        l.status === "active" ? "Offer paused" : "Offer is live",
                      )
                    }
                  >
                    {l.status === "active" ? "Pause" : "Go live"}
                  </button>
                ) : null}
                <button
                  type="button"
                  className={btn("ghost sm") + " danger-b"}
                  onClick={async () => {
                    if (!confirm(`Remove "${l.title}"? Buyers won't see it any more.`)) return;
                    try {
                      await M.removeListing(l.id);
                      toast("Offer removed");
                      await reload();
                    } catch (e) {
                      toast(M.marketFriendly(e), true);
                    }
                  }}
                >
                  Remove
                </button>
              </div>
            </li>
          ))}
        </ul>
      )}
      {edit ? <OfferDialog l={edit} pct={pct} onClose={() => setEdit(null)} onSaved={reload} /> : null}
    </>
  );
}

const toInput = (l: MyListing): M.ListingInput => ({
  id: l.id,
  category: l.category_id,
  title: l.title,
  description: l.description,
  price: +l.price,
  stock: l.stock,
  min_qty: l.min_qty,
  max_qty: l.max_qty,
  delivery_minutes: l.delivery_minutes,
  region: l.region,
  status: l.status === "hidden" ? "paused" : l.status,
});

function OfferDialog({
  l,
  pct,
  onClose,
  onSaved,
}: {
  l: Partial<MyListing>;
  pct: number;
  onClose: () => void;
  onSaved: () => Promise<unknown>;
}) {
  const games = useQuery({
    queryKey: ["mk-games-public"],
    queryFn: async () => (await marketGames(supabase())) as MarketGame[],
  });
  const cats = useQuery({
    queryKey: ["mk-cats-public"],
    queryFn: async () => (await marketCategories(supabase())) as MarketCategory[],
  });
  const [game, setGame] = useState(l.game ?? "");
  const [price, setPrice] = useState(l.price != null ? String(l.price) : "");
  const [busy, setBusy] = useState(false);
  const g = game || games.data?.[0]?.slug || "";
  const list = (cats.data ?? []).filter((c) => c.game === g);
  const p = +price;
  return (
    <Dialog open onOpenChange={(v) => !v && onClose()} title={l.id ? "Edit offer" : "New offer"}>
      {games.data && !games.data.length ? (
        <p className="muted">
          There are no marketplace games yet. The team adds games and categories first; check back soon.
        </p>
      ) : (
        <form
          className="stack-f sell-form"
          onSubmit={async (e) => {
            e.preventDefault();
            const f = new FormData(e.currentTarget);
            const n = (k: string) => (String(f.get(k) ?? "").trim() === "" ? null : +String(f.get(k)));
            setBusy(true);
            try {
              await M.saveListing({
                id: l.id,
                category: String(f.get("category") || ""),
                title: String(f.get("title") || ""),
                description: String(f.get("description") || ""),
                price: p,
                stock: n("stock") ?? 0,
                min_qty: n("min_qty") ?? 1,
                max_qty: n("max_qty"),
                delivery_minutes: n("delivery"),
                region: String(f.get("region") || ""),
                status: f.get("live") === "on" ? "active" : "paused",
              });
              toast(l.id ? "Offer saved" : "Offer added");
              await onSaved();
              onClose();
            } catch (err) {
              toast(M.marketFriendly(err), true);
            } finally {
              setBusy(false);
            }
          }}
        >
          <div className="two">
            <label>
              Game
              <select value={g} onChange={(e) => setGame(e.target.value)} required>
                {(games.data ?? []).map((x) => (
                  <option key={x.slug} value={x.slug}>
                    {x.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Category
              <select name="category" key={g} defaultValue={l.category_id} required>
                {list.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                    {c.unit ? ` (per ${c.unit})` : ""}
                  </option>
                ))}
              </select>
            </label>
          </div>
          {g && cats.data && !list.length ? <p className="err">This game has no categories yet.</p> : null}
          <label>
            Title
            <input
              name="title"
              defaultValue={l.title ?? ""}
              required
              minLength={3}
              maxLength={120}
              placeholder="e.g. Kinah EU, face-to-face trade"
            />
          </label>
          <label>
            Description (optional)
            <textarea
              name="description"
              rows={3}
              maxLength={3000}
              defaultValue={l.description ?? ""}
              placeholder="How you deliver, what the buyer must send you"
            />
          </label>
          <div className="two">
            <label>
              Price per unit, USD
              <input
                name="price"
                type="number"
                min="0.01"
                max="100000"
                step="0.01"
                required
                inputMode="decimal"
                value={price}
                onChange={(e) => setPrice(e.target.value)}
              />
            </label>
            <label>
              Stock
              <input name="stock" type="number" min={0} max={1000000} defaultValue={l.stock ?? 1} required />
            </label>
          </div>
          <p className="sell-gets" aria-live="polite">
            {p > 0 ? (
              <>
                You receive <b>{money(sellerGets(p, pct))}</b> per unit ({pct}% commission).
              </>
            ) : (
              "Set a price to see what you receive."
            )}
          </p>
          <div className="two">
            <label>
              Minimum per order
              <input name="min_qty" type="number" min={1} defaultValue={l.min_qty ?? 1} required />
            </label>
            <label>
              Maximum per order (optional)
              <input name="max_qty" type="number" min={1} defaultValue={l.max_qty ?? ""} />
            </label>
          </div>
          <div className="two">
            <label>
              Delivery time
              <select name="delivery" defaultValue={l.delivery_minutes ?? ""}>
                <option value="">Not set</option>
                {DELIVERY_CHOICES.map(([m, t]) => (
                  <option key={m} value={m}>
                    {t}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Region (optional)
              <select name="region" defaultValue={l.region ?? ""}>
                <option value="">Any</option>
                {REGIONS.map((r) => (
                  <option key={r} value={r}>
                    {r}
                  </option>
                ))}
              </select>
            </label>
          </div>
          {l.status === "hidden" ? (
            <p className="err">
              An admin hid this offer{l.hidden_reason ? `: ${l.hidden_reason}` : ""}. It stays hidden until an admin
              shows it again.
            </p>
          ) : (
            <label className="chk">
              <input type="checkbox" name="live" defaultChecked={l.status !== "paused"} /> Live: buyers can see and buy
              it
            </label>
          )}
          <div className="row l">
            <button className={btn("primary sm")} disabled={busy || !list.length}>
              {l.id ? "Save offer" : "Add offer"}
            </button>
            <button type="button" className={btn("ghost sm")} onClick={onClose}>
              Cancel
            </button>
          </div>
        </form>
      )}
    </Dialog>
  );
}
