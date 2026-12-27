"use client";
import { ordersQuery } from "@/features/orders/api";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import * as R from "@/lib/supabase/rpc/roles";
import { sellersAdmin } from "@/lib/supabase/rpc/market";
import { itemsOf, type Order } from "@/features/orders/dashboard/lib";
import { PAY, STATUS, fmt, type OrderStatus, type PayStatus } from "@/features/orders/types";
import { openEditRole, openSuspend, openTransfer } from "./RoleDialogs";
import { presetName, ROLE_NAME, type UserRow } from "./lib";

// Admin → Members (was "Team & roles → People"): everyone with an account in one list, a filter by kind, and a
// details view per person: a client's orders and who worked on them, or every job a booster did. Read-only views of
// data staff can already read (admin_users() and the orders table); role changes still go through the same RPCs.

type Row = UserRow & { created_at?: string; last_sign_in_at?: string | null };
type Kind = "all" | "client" | "booster" | "admin" | "seller";
const KINDS: Array<[Kind, string]> = [
  ["all", "Everyone"],
  ["client", "Clients"],
  ["booster", "Boosters"],
  ["admin", "Admins & support"],
  ["seller", "Sellers"],
];
const kindOf = (u: Row): Exclude<Kind, "all" | "seller"> => (u.role ? "admin" : u.teams.length ? "booster" : "client");
const KIND_LABEL = { client: "Client", booster: "Booster", admin: "Staff" } as const;
const money = (n: number | string | null | undefined, cur = "USD") => {
  try {
    return new Intl.NumberFormat(undefined, { style: "currency", currency: cur || "USD" }).format(+(n ?? 0));
  } catch {
    return `$${(+(n ?? 0)).toFixed(2)}`;
  }
};

export function Members({ owner }: { owner: boolean }) {
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const [q, setQ] = useState("");
  const [kind, setKind] = useState<Kind>("all");
  const [open, setOpen] = useState<Row | null>(null);
  // the database narrows boosters and staff itself; clients are "no role, no team" so they come from everyone
  const filter = kind === "booster" ? "boosters" : kind === "admin" ? "staff" : "all";
  const users = useQuery({
    queryKey: ["roles-users", q, filter],
    queryFn: () => R.adminUsers<Row>(q, filter),
  });
  // sellers come from the marketplace (22_seller_market.sql); before that file runs the list is simply empty
  const sellers = useQuery({
    queryKey: ["mk-sellers"],
    queryFn: sellersAdmin,
    enabled: kind === "seller",
    retry: false,
  });
  const sellerIds = new Set((sellers.data ?? []).map((x) => x.user_id));
  // same cache as the orders dashboard: staff read every order there already
  const orders = useQuery(ordersQuery(uid, !!open));
  const list = (users.data ?? []).filter(
    (u) => kind === "all" || (kind === "seller" ? sellerIds.has(u.id) : kindOf(u) === kind),
  );
  const reload = () => qc.refetchQueries({ queryKey: ["roles-users"] });

  return (
    <>
      <form
        className="mem-search"
        role="search"
        onSubmit={(e) => {
          e.preventDefault();
          setQ(String(new FormData(e.currentTarget).get("q") || "").trim());
        }}
      >
        <input name="q" defaultValue={q} placeholder="Search e-mail, name or Discord" aria-label="Search members" />
        <button className={btn("primary sm")}>Search</button>
      </form>
      <div className="ah-tabs is-p1 mem-kinds" role="tablist" aria-label="Show">
        {KINDS.map(([k, l]) => (
          <button
            key={k}
            type="button"
            role="tab"
            className="ah-tab"
            aria-selected={kind === k}
            onClick={() => setKind(k)}
          >
            {l}
          </button>
        ))}
      </div>
      {users.error ? <p className="err">{(users.error as Error).message}</p> : null}
      {kind === "seller" && sellers.isFetched && !sellerIds.size ? (
        <div className="mem-empty">
          <b>No sellers yet</b>
          <p className="muted">
            Approve seller applications in the Marketplace tab. Sellers list their own offers; the house runs the games
            and categories.
          </p>
        </div>
      ) : !users.data || (kind === "seller" && !sellers.isFetched) ? (
        <p className="muted" aria-busy="true">
          Loading…
        </p>
      ) : !list.length ? (
        <div className="mem-empty">
          <b>Nobody found</b>
          <p className="muted">Try another word or another filter.</p>
        </div>
      ) : (
        <ul className="mem-list">
          {list.map((u) => {
            const k = kindOf(u);
            return (
              <li key={u.id} data-user={u.id}>
                <button type="button" className="mem-row" onClick={() => setOpen(u)} aria-haspopup="dialog">
                  <span className={`mem-av is-${k}`} aria-hidden="true">
                    {(u.name || u.email).slice(0, 1).toUpperCase()}
                  </span>
                  <span className="mem-who">
                    <b>{u.name || u.email.split("@")[0]}</b>
                    <small>
                      {u.email}
                      {u.discord ? ` · ${u.discord}` : ""}
                    </small>
                  </span>
                  <span className="mem-tags">
                    <span className={`ah-px is-${k === "admin" ? "lv" : k === "booster" ? "p1" : "p2"}`}>
                      {u.role ? ROLE_NAME[u.role] || u.role : KIND_LABEL[k]}
                    </span>
                    {u.suspended ? <span className="ah-px is-hot">Suspended</span> : null}
                  </span>
                  <span className="mem-meta">
                    {k === "booster"
                      ? u.teams.map((t) => t.name).join(", ")
                      : k === "client"
                        ? `${+(u.orders ?? 0)} orders`
                        : presetName(u)}
                  </span>
                  <span className="mem-go" aria-hidden="true">
                    ›
                  </span>
                </button>
              </li>
            );
          })}
        </ul>
      )}
      {open ? (
        <MemberDialog
          u={open}
          owner={owner}
          orders={orders.data}
          loading={orders.isLoading}
          onClose={() => setOpen(null)}
          onChanged={async () => {
            setOpen(null);
            await reload();
          }}
        />
      ) : null}
    </>
  );
}

function MemberDialog({
  u,
  owner,
  orders,
  loading,
  onClose,
  onChanged,
}: {
  u: Row;
  owner: boolean;
  orders: Order[] | undefined;
  loading: boolean;
  onClose: () => void;
  onChanged: () => Promise<void>;
}) {
  const k = kindOf(u);
  const mail = u.email.toLowerCase();
  const asClient = (orders ?? []).filter((o) => o.client_id === u.id || (!!o.email && o.email.toLowerCase() === mail));
  const asBooster = (orders ?? []).filter((o) => o.assigned_to === u.id);
  const spent = asClient.filter((o) => o.payment_status === "paid").reduce((t, o) => t + +o.total, 0);
  const give = async (role: "booster" | "seller") => {
    if (!confirm(`Make ${u.name || u.email} a ${role}? This skips the application.`)) return;
    try {
      await (role === "booster" ? R.makeBooster(u.id) : R.makeSeller(u.id));
      toast(role === "booster" ? "They are a booster now. Ask them to pick their games under My public profile." : "They are a seller now");
      await onChanged();
    } catch (e) {
      toast((e as Error).message || String(e), true);
    }
  };
  return (
    <Dialog open onOpenChange={(v) => !v && onClose()} title={u.name || u.email.split("@")[0]}>
      <div className="mem-dlg">
        <dl className="mem-facts">
          <div>
            <dt>E-mail</dt>
            <dd>
              {u.email}
              {u.confirmed ? "" : " (not confirmed)"}
            </dd>
          </div>
          {u.discord ? (
            <div>
              <dt>Discord</dt>
              <dd>{u.discord}</dd>
            </div>
          ) : null}
          <div>
            <dt>Kind</dt>
            <dd>
              {u.role
                ? `${ROLE_NAME[u.role] || u.role}${u.role === "admin" ? ` · ${presetName(u)}` : ""}`
                : KIND_LABEL[k]}
            </dd>
          </div>
          {u.teams.length ? (
            <div>
              <dt>Teams</dt>
              <dd>
                {u.teams
                  .map((t) => `${t.name} (${t.type === "solo" ? "solo" : t.role === "booster" ? "booster" : "leader"})`)
                  .join(", ")}
              </dd>
            </div>
          ) : null}
          {u.created_at ? (
            <div>
              <dt>Joined</dt>
              <dd>{fmt(u.created_at)}</dd>
            </div>
          ) : null}
          <div>
            <dt>Last sign-in</dt>
            <dd>{u.last_sign_in_at ? fmt(u.last_sign_in_at) : "never"}</dd>
          </div>
          <div>
            <dt>Two-factor</dt>
            <dd>{u.mfa ? "On" : "Off"}</dd>
          </div>
          {u.suspended ? (
            <div>
              <dt>Suspended</dt>
              <dd>{u.suspended_reason || "yes"}</dd>
            </div>
          ) : null}
        </dl>

        {loading ? (
          <p className="muted" aria-busy="true">
            Loading orders…
          </p>
        ) : (
          <>
            {k !== "booster" || asClient.length ? (
              <section className="mem-sec">
                <h3 className="ah-h3">
                  Orders placed{" "}
                  <small className="muted">
                    · {asClient.length} · {money(spent)} paid
                  </small>
                </h3>
                <OrderTable rows={asClient} who="booster" />
              </section>
            ) : null}
            {k === "booster" || asBooster.length ? (
              <section className="mem-sec">
                <h3 className="ah-h3">
                  Jobs done as booster <small className="muted">· {asBooster.length}</small>
                </h3>
                <OrderTable rows={asBooster} who="client" />
              </section>
            ) : null}
          </>
        )}

        {u.role === "owner" ? null : (
          <div className="mem-act">
            {u.confirmed && !u.suspended ? (
              <>
                {u.teams.length ? null : (
                  <button className={btn("ghost sm")} onClick={() => void give("booster")}>
                    Make booster
                  </button>
                )}
                <button className={btn("ghost sm")} onClick={() => void give("seller")}>
                  Make seller
                </button>
              </>
            ) : null}
            <button
              className={btn("ghost sm")}
              onClick={async () => {
                // one dialog at a time: close the details, then open the role editor
                onClose();
                if (await openEditRole(u, owner)) await onChanged();
              }}
            >
              Change role
            </button>
            <button
              className={btn("ghost sm")}
              onClick={async () => {
                if (u.suspended) {
                  try {
                    await R.setSuspended(u.id, false);
                    toast("Account active again");
                    await onChanged();
                  } catch (e) {
                    toast((e as Error).message || String(e), true);
                  }
                } else {
                  onClose();
                  if (await openSuspend(u)) await onChanged();
                }
              }}
            >
              {u.suspended ? "Unsuspend" : "Suspend"}
            </button>
            {owner && u.confirmed && !u.suspended ? (
              <button
                className={btn("ghost sm") + " danger-b"}
                onClick={async () => {
                  onClose();
                  if (await openTransfer(u)) {
                    await useAuth.getState().loadRole();
                    location.reload();
                  }
                }}
              >
                Make Owner…
              </button>
            ) : null}
          </div>
        )}
      </div>
    </Dialog>
  );
}

/** A person's orders: what was ordered, the state, and who was on the other side (booster for a client's orders,
 *  client for a booster's jobs). */
function OrderTable({ rows, who }: { rows: Order[]; who: "booster" | "client" }) {
  if (!rows.length) return <p className="muted">None yet.</p>;
  return (
    <div className="table-wrap">
      <table className="ledger-t mem-orders">
        <thead>
          <tr>
            <th>Order</th>
            <th>What</th>
            <th>State</th>
            <th>{who === "booster" ? "Done by" : "Client"}</th>
            <th>Total</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((o) => (
            <tr key={o.id}>
              <td>
                <b>{o.code}</b>
                <br />
                <small className="muted">{fmt(o.created_at)}</small>
              </td>
              <td>
                {o.game_name || o.game || ""}
                <br />
                <small className="muted">
                  {itemsOf(o)
                    .map((i) => `${i.qty > 1 ? `${i.qty}× ` : ""}${i.title}`)
                    .join(", ")}
                </small>
              </td>
              <td>
                {STATUS[o.status as OrderStatus] || o.status}
                <br />
                <small className="muted">{PAY[o.payment_status as PayStatus] || o.payment_status}</small>
              </td>
              <td>
                {who === "booster"
                  ? o.assigned_name || <span className="muted">not assigned</span>
                  : o.customer_name || o.email || ""}
              </td>
              <td>{money(o.total, o.currency)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
