"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { can, useAuth } from "@/features/auth/store";
import { supabase } from "@/lib/supabase/client";
import { marketCategories, marketGames } from "@/lib/supabase/table-reads";
import * as M from "@/lib/supabase/rpc/market";
import type { MarketCategory, MarketGame, MarketKind, SellerAdmin, SellerRankRow } from "@/lib/supabase/rpc/market";
import { whenFmt } from "./lib";

// Admin → Members → Marketplace (22_seller_market.sql). Admins run the games, categories and money settings, decide
// seller applications, hide offers, suspend sellers and record payouts. Sellers set their own prices: there is no
// price field for admins here on purpose. The database checks every permission again.

type Part = "apps" | "sellers" | "games" | "offers" | "settings";
const money = (n: number | string | null | undefined) => {
  try {
    return new Intl.NumberFormat(undefined, { style: "currency", currency: "USD" }).format(+(n ?? 0));
  } catch {
    return `$${(+(n ?? 0)).toFixed(2)}`;
  }
};
async function act<T>(fn: () => Promise<T>, ok?: string): Promise<T | undefined> {
  try {
    const v = await fn();
    if (ok) toast(ok);
    return v;
  } catch (e) {
    toast(M.marketFriendly(e), true);
    return undefined;
  }
}
const str = (f: FormData, k: string) => String(f.get(k) ?? "").trim();

export function MarketAdmin({ owner }: { owner: boolean }) {
  const auth = useAuth();
  const canUsers = can(auth, "users"),
    canCatalog = can(auth, "catalog"),
    canPay = can(auth, "payouts"),
    canSettings = owner || can(auth, "settings");
  const parts = (
    [
      canUsers && ["apps", "Seller applications"],
      (canUsers || canPay) && ["sellers", "Sellers & payouts"],
      canCatalog && ["games", "Games & categories"],
      (canCatalog || canUsers) && ["offers", "Offers"],
      canSettings && ["settings", "Commission & protection"],
    ] as ([Part, string] | false)[]
  ).filter((x): x is [Part, string] => !!x);
  const [part, setPart] = useState<Part | null>(null);
  const cur = part && parts.some((p) => p[0] === part) ? part : parts[0]?.[0];
  if (!cur) return <p className="muted">Your role has no marketplace permissions.</p>;
  return (
    <div className="mk-admin">
      <p className="muted">
        Sellers list their own offers and set their own prices. You decide the games and categories, approve sellers,
        and pay them once buyers confirm. Buyers see the marketplace only when it is switched on for the site.
      </p>
      <div className="ah-tabs is-p2 mem-kinds" role="tablist" aria-label="Marketplace">
        {parts.map(([k, l]) => (
          <button
            key={k}
            type="button"
            role="tab"
            className="ah-tab"
            aria-selected={cur === k}
            onClick={() => setPart(k)}
          >
            {l}
          </button>
        ))}
      </div>
      <div role="tabpanel" aria-label={parts.find((p) => p[0] === cur)?.[1]}>
        {cur === "apps" ? <Applications /> : null}
        {cur === "sellers" ? <Sellers canUsers={canUsers} canPay={canPay} /> : null}
        {cur === "games" ? <Games /> : null}
        {cur === "offers" ? <Offers canHide={canCatalog} /> : null}
        {cur === "settings" ? <Settings /> : null}
      </div>
    </div>
  );
}

// ── seller applications ──
function Applications() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["mk-apps"], queryFn: () => M.sellerApplications("pending") });
  const decide = async (id: string, d: "approve" | "reject", note: string, b: HTMLButtonElement) => {
    if (d === "reject" && !confirm("Reject this application?")) return;
    b.disabled = true;
    const r = await act(
      () => M.reviewSellerApplication(id, d, note),
      d === "approve" ? "Approved. They can list offers now." : "Rejected",
    );
    b.disabled = false;
    if (r !== undefined)
      await Promise.all([
        qc.refetchQueries({ queryKey: ["mk-apps"] }),
        qc.invalidateQueries({ queryKey: ["mk-sellers"] }),
      ]);
  };
  if (q.error) return <p className="err">{M.marketFriendly(q.error)}</p>;
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  if (!q.data.length)
    return (
      <div className="mem-empty">
        <b>Nothing waiting</b>
        <p className="muted">New seller applications appear here. Signed-in users apply from the Sell page.</p>
      </div>
    );
  return (
    <ul className="mk-cards">
      {q.data.map((a) => (
        <li key={a.id} className="card app-card" data-seller-app={a.id}>
          <div className="row l">
            <b>{a.name || a.email}</b>
            <small className="muted">
              {a.email} · Discord {a.discord || "-"} · {whenFmt(a.created_at)}
            </small>
          </div>
          <p>
            {a.games.map((g) => (
              <span className="chip" key={g}>
                {g}{" "}
              </span>
            ))}
          </p>
          <p>
            <b>Wants to sell:</b> {a.sells}
          </p>
          {a.experience ? (
            <p>
              <b>Experience:</b> {a.experience}
            </p>
          ) : null}
          {a.note ? (
            <p>
              <b>Note:</b> {a.note}
            </p>
          ) : null}
          <form className="row l" onSubmit={(e) => e.preventDefault()}>
            <input name="note" placeholder="Note to keep (optional)" maxLength={300} aria-label="Decision note" />
            <button
              type="button"
              className={btn("primary sm")}
              onClick={(e) =>
                void decide(a.id, "approve", str(new FormData(e.currentTarget.form!), "note"), e.currentTarget)
              }
            >
              Approve
            </button>
            <button
              type="button"
              className={btn("ghost sm") + " danger-b"}
              onClick={(e) =>
                void decide(a.id, "reject", str(new FormData(e.currentTarget.form!), "note"), e.currentTarget)
              }
            >
              Reject
            </button>
          </form>
        </li>
      ))}
    </ul>
  );
}

// ── sellers and payouts ──
function Sellers({ canUsers, canPay }: { canUsers: boolean; canPay: boolean }) {
  const q = useQuery({ queryKey: ["mk-sellers"], queryFn: M.sellersAdmin });
  const [edit, setEdit] = useState<SellerAdmin | null>(null);
  const [pay, setPay] = useState<SellerAdmin | null>(null);
  if (q.error) return <p className="err">{M.marketFriendly(q.error)}</p>;
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  if (!q.data.length)
    return (
      <div className="mem-empty">
        <b>No sellers yet</b>
        <p className="muted">Approve a seller application and the seller shows up here.</p>
      </div>
    );
  const owed = q.data.reduce((n, s) => n + +s.available, 0);
  return (
    <>
      {canPay ? (
        <p className="mk-owed">
          Ready to pay out: <b>{money(owed)}</b>{" "}
          <small className="muted">(sales buyers confirmed or that passed the protection period, not paid yet)</small>
        </p>
      ) : null}
      <div className="mk-table-wrap">
        <table className="mk-table">
          <caption className="sr-only">Sellers</caption>
          <thead>
            <tr>
              <th scope="col">Seller</th>
              <th scope="col">Status</th>
              <th scope="col">Rank</th>
              <th scope="col">Offers</th>
              <th scope="col">Sales</th>
              <th scope="col">On hold</th>
              <th scope="col">Ready to pay</th>
              <th scope="col">Paid out</th>
              <th scope="col">
                <span className="sr-only">Actions</span>
              </th>
            </tr>
          </thead>
          <tbody>
            {q.data.map((s) => (
              <tr key={s.user_id} data-seller={s.user_id}>
                <th scope="row">
                  <b>{s.name}</b>
                  <small className="muted">{s.email}</small>
                  {canPay && (s.payout_method || s.payout_details) ? (
                    <small className="muted">
                      Pays to: {[s.payout_method, s.payout_details].filter(Boolean).join(" · ")}
                    </small>
                  ) : null}
                </th>
                <td>
                  {s.status === "active" ? (
                    <span className="ah-px is-p2">Active</span>
                  ) : (
                    <span className="ah-px is-hot" title={s.status_reason || undefined}>
                      Suspended
                    </span>
                  )}
                  {s.commission_percent != null ? (
                    <small className="muted">Own fee {+s.commission_percent}%</small>
                  ) : null}
                </td>
                <td>
                  {s.rank ? (
                    <>
                      {M.RANK_NAME[s.rank.rank]}
                      <small className="muted">{money(s.rank.sales_60)} in 60 days</small>
                    </>
                  ) : (
                    "–"
                  )}
                </td>
                <td>{s.offers}</td>
                <td>{s.sales}</td>
                <td>{money(s.pending)}</td>
                <td>
                  <b>{money(s.available)}</b>
                </td>
                <td>{money(s.paid_out)}</td>
                <td className="mk-acts">
                  {canUsers ? (
                    <button type="button" className={btn("ghost sm")} onClick={() => setEdit(s)}>
                      Manage
                    </button>
                  ) : null}
                  {canPay ? (
                    <button
                      type="button"
                      className={btn("primary sm")}
                      disabled={+s.available <= 0}
                      onClick={() => setPay(s)}
                    >
                      Record payout
                    </button>
                  ) : null}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {edit ? <ManageSeller s={edit} onClose={() => setEdit(null)} /> : null}
      {pay ? <PaySeller s={pay} onClose={() => setPay(null)} /> : null}
    </>
  );
}

function ManageSeller({ s, onClose }: { s: SellerAdmin; onClose: () => void }) {
  const qc = useQueryClient();
  const [busy, setBusy] = useState(false);
  return (
    <Dialog open onOpenChange={(v) => !v && onClose()} title={`Manage ${s.name}`} small>
      <form
        className="stack-f"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget);
          const fee = str(f, "fee");
          setBusy(true);
          const r = await act(
            () =>
              M.setSeller(
                s.user_id,
                str(f, "status") as "active" | "suspended",
                str(f, "reason"),
                fee === "" ? null : +fee,
              ),
            "Saved",
          );
          setBusy(false);
          if (r !== undefined) {
            await qc.refetchQueries({ queryKey: ["mk-sellers"] });
            onClose();
          }
        }}
      >
        <label>
          Status
          <select name="status" defaultValue={s.status}>
            <option value="active">Active: offers are shown</option>
            <option value="suspended">Suspended: offers hidden, no new offers</option>
          </select>
        </label>
        <label>
          Reason (kept with a suspension)
          <input name="reason" defaultValue={s.status_reason ?? ""} maxLength={500} />
        </label>
        <label>
          Own commission % (empty = by rank)
          <input name="fee" type="number" min={0} max={99} step="0.01" defaultValue={s.commission_percent ?? ""} />
        </label>
        <p className="muted">A new commission applies to new sales only.</p>
        <div className="row l">
          <button className={btn("primary sm")} disabled={busy}>
            Save
          </button>
          <button type="button" className={btn("ghost sm")} onClick={onClose}>
            Cancel
          </button>
        </div>
      </form>
    </Dialog>
  );
}

function PaySeller({ s, onClose }: { s: SellerAdmin; onClose: () => void }) {
  const qc = useQueryClient();
  const fee = +(s.payout_fee ?? 0);
  const net = +(+s.available - fee).toFixed(2);
  const [busy, setBusy] = useState(false);
  return (
    <Dialog open onOpenChange={(v) => !v && onClose()} title={`Pay ${s.name}`} small>
      <form
        className="stack-f"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget);
          setBusy(true);
          const r = await act(() => M.paySeller(s.user_id, net, str(f, "method"), str(f, "reference"), str(f, "note")));
          setBusy(false);
          if (r) {
            toast(`Recorded a payout of ${money(r.amount)}`);
            await qc.refetchQueries({ queryKey: ["mk-sellers"] });
            onClose();
          }
        }}
      >
        <p>
          Send <b>{money(net)}</b> to the seller first, then record it here. It covers every sale ready to pay now.
        </p>
        <p className="muted">
          Sales {money(s.available)} − withdrawal fee {money(fee)}
          {s.rank ? ` (${M.RANK_NAME[s.rank.rank]}: ${+s.rank.fee_percent}% + ${money(s.rank.fee_fixed)})` : ""} ={" "}
          {money(net)}
        </p>
        {net <= 0 ? <p className="err">The sales are not more than the fee. Wait for more sales.</p> : null}
        {s.payout_method || s.payout_details ? (
          <p className="muted">
            Seller&apos;s payout details: {[s.payout_method, s.payout_details].filter(Boolean).join(" · ")}
          </p>
        ) : (
          <p className="muted">The seller has not added payout details yet.</p>
        )}
        <label>
          Paid with
          <input
            name="method"
            defaultValue={s.payout_method ?? ""}
            maxLength={40}
            required
            placeholder="PayPal, bank, crypto…"
          />
        </label>
        <label>
          Transaction reference
          <input name="reference" maxLength={200} required />
        </label>
        <label>
          Note (optional)
          <input name="note" maxLength={1000} />
        </label>
        <div className="row l">
          <button className={btn("primary sm")} disabled={busy || net <= 0}>
            Record payout
          </button>
          <button type="button" className={btn("ghost sm")} onClick={onClose}>
            Cancel
          </button>
        </div>
      </form>
    </Dialog>
  );
}

// ── games and categories ──
const loadGames = async () => (await marketGames(supabase())) as MarketGame[];
const loadCategories = async () => (await marketCategories(supabase())) as MarketCategory[];
const KINDS = Object.entries(M.KIND_NAME) as [MarketKind, string][];

function Games() {
  const qc = useQueryClient();
  const games = useQuery({ queryKey: ["mk-games"], queryFn: loadGames });
  const cats = useQuery({ queryKey: ["mk-cats"], queryFn: loadCategories });
  const [cat, setCat] = useState<Partial<MarketCategory> | null>(null);
  const [game, setGame] = useState<Partial<MarketGame> | null>(null);
  const reload = () =>
    Promise.all([qc.refetchQueries({ queryKey: ["mk-games"] }), qc.refetchQueries({ queryKey: ["mk-cats"] })]);
  const err = games.error || cats.error;
  if (err) return <p className="err">{M.marketFriendly(err)}</p>;
  if (!games.data || !cats.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  return (
    <>
      <div className="row l">
        <button
          type="button"
          className={btn("primary sm")}
          onClick={() => setGame({ active: true, sort: games.data.length })}
        >
          + Add game
        </button>
      </div>
      {!games.data.length ? (
        <div className="mem-empty">
          <b>No marketplace games yet</b>
          <p className="muted">
            Add a game, then the categories sellers can list in (for example Kinah, Items, Accounts).
          </p>
        </div>
      ) : (
        <ul className="mk-games-admin">
          {games.data.map((g) => {
            const list = cats.data.filter((c) => c.game === g.slug);
            return (
              <li key={g.slug} className="card" data-market-game={g.slug}>
                <div className="row l">
                  <h3>{g.name}</h3>
                  <small className="muted">{g.slug}</small>
                  {g.active ? null : <span className="ah-px is-hot">Hidden</span>}
                  <button type="button" className={btn("ghost sm")} onClick={() => setGame(g)}>
                    Edit game
                  </button>
                  <button
                    type="button"
                    className={btn("ghost sm")}
                    onClick={() => setCat({ game: g.slug, kind: "currency", active: true, sort: list.length })}
                  >
                    + Category
                  </button>
                </div>
                {list.length ? (
                  <ul className="mk-cat-list">
                    {list.map((c) => (
                      <li key={c.id}>
                        <button
                          type="button"
                          className="mk-cat"
                          onClick={() => setCat(c)}
                          aria-label={`Edit category ${c.name}`}
                        >
                          <b>{c.name}</b>
                          <small>
                            {M.KIND_NAME[c.kind]}
                            {c.unit ? ` · per ${c.unit}` : ""}
                            {c.active ? "" : " · hidden"}
                          </small>
                        </button>
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p className="muted">No categories yet: sellers can&apos;t list in this game until it has one.</p>
                )}
              </li>
            );
          })}
        </ul>
      )}
      {game ? (
        <Dialog
          open
          onOpenChange={(v) => !v && setGame(null)}
          title={game.slug ? `Edit ${game.name}` : "Add a game"}
          small
        >
          <form
            className="stack-f"
            onSubmit={async (e) => {
              e.preventDefault();
              const f = new FormData(e.currentTarget);
              const r = await act(
                () =>
                  M.saveGame({
                    slug: game.slug || str(f, "slug"),
                    name: str(f, "name"),
                    active: f.get("active") === "on",
                    sort: +str(f, "sort") || 0,
                    image: str(f, "image"),
                  }),
                "Saved",
              );
              if (r !== undefined) {
                await reload();
                setGame(null);
              }
            }}
          >
            <label>
              Name
              <input name="name" defaultValue={game.name ?? ""} required maxLength={80} />
            </label>
            {game.slug ? null : (
              <label>
                Id in links (lowercase, dashes)
                <input name="slug" required pattern="[a-z0-9][a-z0-9\-]{0,59}" placeholder="aion-2" />
              </label>
            )}
            <label>
              Picture link (optional)
              <input name="image" type="url" defaultValue={game.image ?? ""} maxLength={500} />
            </label>
            <label>
              Order
              <input name="sort" type="number" defaultValue={game.sort ?? 0} />
            </label>
            <label className="chk">
              <input name="active" type="checkbox" defaultChecked={game.active ?? true} /> Shown on the marketplace
            </label>
            <div className="row l">
              <button className={btn("primary sm")}>Save</button>
              <button type="button" className={btn("ghost sm")} onClick={() => setGame(null)}>
                Cancel
              </button>
            </div>
          </form>
        </Dialog>
      ) : null}
      {cat ? (
        <Dialog
          open
          onOpenChange={(v) => !v && setCat(null)}
          title={cat.id ? `Edit ${cat.name}` : "Add a category"}
          small
        >
          <form
            className="stack-f"
            onSubmit={async (e) => {
              e.preventDefault();
              const f = new FormData(e.currentTarget);
              const r = await act(
                () =>
                  M.saveCategory({
                    id: cat.id,
                    game: str(f, "game"),
                    name: str(f, "name"),
                    kind: str(f, "kind") as MarketKind,
                    unit: str(f, "unit"),
                    active: f.get("active") === "on",
                    sort: +str(f, "sort") || 0,
                  }),
                "Saved",
              );
              if (r !== undefined) {
                await reload();
                setCat(null);
              }
            }}
          >
            <label>
              Game
              <select name="game" defaultValue={cat.game}>
                {games.data.map((g) => (
                  <option key={g.slug} value={g.slug}>
                    {g.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Name
              <input name="name" defaultValue={cat.name ?? ""} required maxLength={60} placeholder="Kinah" />
            </label>
            <label>
              Type
              <select name="kind" defaultValue={cat.kind ?? "currency"}>
                {KINDS.map(([k, l]) => (
                  <option key={k} value={k}>
                    {l}
                  </option>
                ))}
              </select>
            </label>
            <label>
              One unit is (optional)
              <input name="unit" defaultValue={cat.unit ?? ""} maxLength={40} placeholder="1M Kinah" />
            </label>
            <label>
              Order
              <input name="sort" type="number" defaultValue={cat.sort ?? 0} />
            </label>
            <label className="chk">
              <input name="active" type="checkbox" defaultChecked={cat.active ?? true} /> Sellers can list here and
              buyers see it
            </label>
            <div className="row l">
              <button className={btn("primary sm")}>Save</button>
              <button type="button" className={btn("ghost sm")} onClick={() => setCat(null)}>
                Cancel
              </button>
            </div>
          </form>
        </Dialog>
      ) : null}
    </>
  );
}

// ── offers ──
function Offers({ canHide }: { canHide: boolean }) {
  const qc = useQueryClient();
  const [q, setQ] = useState("");
  const [status, setStatus] = useState("all");
  const list = useQuery({ queryKey: ["mk-offers", q, status], queryFn: () => M.listingsAdmin(q, status) });
  const toggle = async (id: string, hide: boolean) => {
    const reason = hide ? prompt("Why is this offer hidden? The seller sees this.") : null;
    if (hide && reason === null) return;
    if (
      (await act(
        () => M.hideListing(id, hide, reason),
        hide ? "Offer hidden" : "Offer shown again (paused until the seller turns it on)",
      )) !== undefined
    )
      await qc.refetchQueries({ queryKey: ["mk-offers"] });
  };
  return (
    <>
      <form
        className="mem-search"
        role="search"
        onSubmit={(e) => {
          e.preventDefault();
          setQ(str(new FormData(e.currentTarget), "q"));
        }}
      >
        <input name="q" defaultValue={q} placeholder="Search offer title or seller" aria-label="Search offers" />
        <select value={status} onChange={(e) => setStatus(e.target.value)} aria-label="Status">
          <option value="all">All</option>
          <option value="active">Active</option>
          <option value="paused">Paused</option>
          <option value="hidden">Hidden by an admin</option>
        </select>
        <button className={btn("primary sm")}>Search</button>
      </form>
      {list.error ? (
        <p className="err">{M.marketFriendly(list.error)}</p>
      ) : !list.data ? (
        <p className="muted" aria-busy="true">
          Loading…
        </p>
      ) : !list.data.length ? (
        <div className="mem-empty">
          <b>No offers</b>
          <p className="muted">Offers appear here as soon as sellers list them.</p>
        </div>
      ) : (
        <div className="mk-table-wrap">
          <table className="mk-table">
            <caption className="sr-only">Offers</caption>
            <thead>
              <tr>
                <th scope="col">Offer</th>
                <th scope="col">Seller</th>
                <th scope="col">Price</th>
                <th scope="col">Stock</th>
                <th scope="col">Status</th>
                {canHide ? (
                  <th scope="col">
                    <span className="sr-only">Actions</span>
                  </th>
                ) : null}
              </tr>
            </thead>
            <tbody>
              {list.data.map((l) => (
                <tr key={l.id} data-offer={l.id}>
                  <th scope="row">
                    <b>{l.title}</b>
                    <small className="muted">
                      {l.game} · {l.category}
                    </small>
                  </th>
                  <td>
                    {l.seller}
                    {l.seller_status !== "active" ? <small className="muted">suspended</small> : null}
                  </td>
                  <td>{money(l.price)}</td>
                  <td>{l.stock}</td>
                  <td>
                    <span
                      className={`ah-px ${l.status === "active" ? "is-p2" : l.status === "hidden" ? "is-hot" : "is-lv"}`}
                    >
                      {l.status === "hidden" ? "Hidden" : l.status === "paused" ? "Paused" : "Active"}
                    </span>
                    {l.hidden_reason ? <small className="muted">{l.hidden_reason}</small> : null}
                  </td>
                  {canHide ? (
                    <td className="mk-acts">
                      <button
                        type="button"
                        className={btn("ghost sm") + (l.status === "hidden" ? "" : " danger-b")}
                        onClick={() => void toggle(l.id, l.status !== "hidden")}
                      >
                        {l.status === "hidden" ? "Show" : "Hide"}
                      </button>
                    </td>
                  ) : null}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

// ── commission and protection ──
function Settings() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["mk-settings"], queryFn: M.settingsGet });
  const [busy, setBusy] = useState(false);
  if (q.error) return <p className="err">{M.marketFriendly(q.error)}</p>;
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const s = q.data;
  return (
    <>
      <Ranks />
      <form
        className="card stack-f mk-settings"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget);
          setBusy(true);
          const r = await act(
            () =>
              M.settingsSave({
                commission_percent: s.commission_percent, // 53: the ranks decide now
                protection_days: +str(f, "days"),
                unpaid_hours: +str(f, "hours"),
              }),
            "Saved",
          );
          setBusy(false);
          if (r) qc.setQueryData(["mk-settings"], r);
        }}
      >
        <label>
          Protection period, days
          <input name="days" type="number" min={1} max={30} defaultValue={s.protection_days} required />
        </label>
        <p className="muted">
          After the seller marks an order delivered, the buyer has this long to confirm or open a dispute. With no
          dispute, the sale completes by itself and the seller&apos;s share becomes ready to pay.
        </p>
        <label>
          Cancel unpaid orders after, hours
          <input name="hours" type="number" min={1} max={168} defaultValue={s.unpaid_hours} required />
        </label>
        <p className="muted">The offer&apos;s stock is held for an unpaid order until then.</p>
        <div className="row l">
          <button className={btn("primary sm")} disabled={busy}>
            Save
          </button>
          {s.updated_at ? <small className="muted">Last changed {whenFmt(s.updated_at)}</small> : null}
        </div>
      </form>
    </>
  );
}

// ── 53: seller ranks: commission and withdrawal fee ──
const COLS = [
  ["min_sales", "Sales in 60 days from, $", 1e9],
  ["commission_percent", "Commission, %", 99],
  ["fee_percent", "Withdrawal fee, %", 50],
  ["fee_fixed", "Withdrawal fee, + $", 100],
] as const;
function Ranks() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["mk-ranks"], queryFn: M.ranksGet });
  const [busy, setBusy] = useState(false);
  if (q.error) return <p className="err">{M.marketFriendly(q.error)}</p>;
  if (!q.data) return null;
  const ranks = q.data;
  return (
    <form
      className="card stack-f mk-ranks"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        const next: SellerRankRow[] = ranks.map((r) => {
          const n = (k: string) => +str(f, `${r.rank}-${k}`);
          return {
            rank: r.rank,
            min_sales: r.rank === "bronze" ? 0 : n("min_sales"),
            commission_percent: n("commission_percent"),
            fee_percent: n("fee_percent"),
            fee_fixed: n("fee_fixed"),
          };
        });
        setBusy(true);
        const r = await act(() => M.ranksSave(next), "Saved");
        setBusy(false);
        if (r) qc.setQueryData(["mk-ranks"], r);
      }}
    >
      <h3>Seller ranks</h3>
      <p className="muted">
        A seller&apos;s completed sales of the last 60 days decide the rank. The commission counts for new sales, the
        withdrawal fee is taken from every payout.
      </p>
      <div className="mk-table-wrap" tabIndex={0} role="region" aria-label="Seller ranks">
        <table className="mk-table">
          <thead>
            <tr>
              <th scope="col">Rank</th>
              {COLS.map(([k, l]) => (
                <th key={k} scope="col">
                  {l}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {ranks.map((r) => (
              <tr key={r.rank}>
                <th scope="row">
                  <b>{M.RANK_NAME[r.rank]}</b>
                </th>
                {COLS.map(([k, l, max]) => (
                  <td key={k}>
                    <input
                      name={`${r.rank}-${k}`}
                      aria-label={`${M.RANK_NAME[r.rank]}: ${l}`}
                      type="number"
                      min={0}
                      max={max}
                      step="0.01"
                      defaultValue={r[k]}
                      required
                      disabled={r.rank === "bronze" && k === "min_sales"}
                    />
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="row l">
        <button className={btn("primary sm")} disabled={busy}>
          Save ranks
        </button>
      </div>
    </form>
  );
}
