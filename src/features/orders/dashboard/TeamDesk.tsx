"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { useStore } from "@/features/catalog/use-store";
import { routeOrder, teamOrders, type TeamOrder } from "@/lib/supabase/rpc/orders";
import { guard, orderKeys, POLL, pollEvery } from "../api";
import { StageBadge } from "../StageBadge";
import { ago, fmt } from "../types";

type View = "active" | "archive";

/** The Orders desk of a team leader (48_team_desk_and_pay_place.sql): the orders of their own team with the service, the
 *  stage and the booster. No client, no price. The only buttons move an order between teams. */
export function TeamDesk() {
  const uid = useAuth((s) => s.session?.user.id) ?? "";
  const teams = useStore().data?.teams ?? [];
  const qc = useQueryClient();
  const [view, setView] = useState<View>("active");
  const [q, setQ] = useState("");
  const list = useQuery({
    queryKey: orderKeys.team(uid),
    queryFn: teamOrders,
    refetchInterval: pollEvery(POLL.slow),
    retry: false,
  });
  const name = (id: string) => teams.find((t) => t.id === id)?.name || "your team";
  const move = (o: TeamOrder, action: "take" | "pass" | "accept" | "decline", ok: string, team?: string) =>
    guard(async () => {
      if (action === "decline" && !confirm(`Pass job ${o.ref} back to the owner?`)) return;
      await routeOrder(o.id, action, team);
      await qc.invalidateQueries({ queryKey: orderKeys.team(uid) });
      toast(ok);
    });
  const find = q.trim().toLowerCase();
  const rows = (list.data ?? []).filter(
    (o) =>
      o.archived === (view === "archive") &&
      (!find ||
        [o.ref, o.game_name, o.category, o.booster, ...o.lines.map((l) => l.title)].join(" ").toLowerCase().includes(find)),
  );
  return (
    <div className="wrap dash" data-team-desk>
      <div className="dash-head">
        <div>
          <h1>Your team’s orders</h1>
          <p className="muted">What your team works on and how far it is. Client details and prices are with the admins.</p>
        </div>
      </div>
      <div className="dash-filters">
        <div className="seg" role="group" aria-label="Which orders">
          {(["active", "archive"] as const).map((v) => (
            <button key={v} type="button" className={view === v ? "on" : ""} aria-pressed={view === v} onClick={() => setView(v)}>
              {v === "active" ? "Active" : "Archive"}
            </button>
          ))}
        </div>
        <input
          type="search"
          placeholder="Search job, game, service, booster…"
          aria-label="Search your team’s orders"
          value={q}
          onChange={(e) => setQ(e.target.value)}
        />
      </div>
      {list.isPending ? <p className="muted">Loading…</p> : null}
      {list.isError ? (
        <p className="notice" role="alert">
          {/could not find the function|does not exist|schema cache|PGRST202/i.test((list.error as Error).message)
            ? "This list needs the latest database update. Ask the owner to run supabase/48_team_desk_and_pay_place.sql."
            : (list.error as Error).message}
        </p>
      ) : null}
      {list.isSuccess && !rows.length ? (
        <div className="empty">
          <h2>No orders here</h2>
          <p>Orders for your team show up here.</p>
        </div>
      ) : null}
      {rows.map((o) => {
        const can = (a: TeamOrder["actions"][number]) => o.actions.includes(a);
        return (
          <article key={o.id} className={`ord ${o.archived ? "arch" : ""}`} data-team-order={o.ref}>
            <header>
              <b className="code">{o.ref}</b>
              <StageBadge stage={o.stage} who="staff" />
              <span className="badge team">{o.accepted ? name(o.team_id) : `Asked for ${name(o.team_id)}`}</span>
              <span className="muted when" title={fmt(o.created_at)}>
                {ago(o.created_at)}
              </span>
            </header>
            <div className="ord-body">
              <div>
                <p className="muted">
                  {o.game_name || "Custom request"}
                  {o.category ? ` · ${o.category}` : ""} ·{" "}
                  {o.booster ? (
                    <>
                      Booster: <b>{o.booster}</b>
                    </>
                  ) : (
                    "No booster yet"
                  )}
                </p>
                <ul className="ord-items">
                  {o.lines.map((l, i) => (
                    <li key={i}>
                      {l.title} ×{l.qty ?? 1}
                      {l.opts ? <span className="muted"> {l.opts}</span> : null}
                    </li>
                  ))}
                </ul>
              </div>
              <div className="ord-acts">
                {can("accept") ? (
                  <button className={btn("primary sm")} onClick={() => void move(o, "accept", "Your team has this order now.")}>
                    Accept order
                  </button>
                ) : null}
                {can("take") ? (
                  <button className={btn("ghost sm")} onClick={() => void move(o, "take", "Your team has this order now.")}>
                    Take it
                  </button>
                ) : null}
                {can("pass") ? (
                  <select
                    className="pass-sel"
                    aria-label={`Pass ${o.ref} to a team`}
                    value=""
                    onChange={(e) => e.target.value && void move(o, "pass", `Passed to ${name(e.target.value)}.`, e.target.value)}
                  >
                    <option value="">Pass to team…</option>
                    {teams
                      .filter((t) => t.id !== o.team_id)
                      .map((t) => (
                        <option key={t.id} value={t.id}>
                          {t.name}
                        </option>
                      ))}
                  </select>
                ) : null}
                {can("decline") ? (
                  <button className={btn("ghost sm") + " danger-b"} onClick={() => void move(o, "decline", "Passed back to the owner.")}>
                    Pass back to the owner
                  </button>
                ) : null}
              </div>
            </div>
          </article>
        );
      })}
    </div>
  );
}
