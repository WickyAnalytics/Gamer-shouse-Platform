// Staff dashboard logic (legacy console.js applyFilters / renderStats / renderKpis / toCSV). Pure.
import type { Row } from "@/lib/supabase/table-reads";
import type { Queue } from "@/lib/access";

export type Order = Row<"orders">;
/** The reference boosters and Discord see (job_ref, 27_job_board.sql). */
export const jobRef = (id: string) => "J-" + id.replace(/-/g, "").slice(0, 6).toUpperCase();
export type OItem = { title: string; qty: number; price?: number | null; opts?: string };
export const itemsOf = (o: Pick<Order, "items">): OItem[] =>
  Array.isArray(o.items) ? (o.items as unknown as OItem[]) : [];
/** What one part of the Orders desk holds (access.ts queuesOf). `a` = what order_views sent for the order. */
export const inQueue = (q: Queue, o: Order, a?: { actions: readonly string[]; release_requested?: boolean }): boolean =>
  !o.archived &&
  (q === "check"
    ? o.stage === "proof_review" || !!a?.release_requested || !!o.work_hold
    : q === "assign"
      ? o.stage === "open" || o.stage === "applied"
      : q === "unpaid"
        ? o.payment_status === "unpaid" && o.status !== "cancelled"
        : !!a?.actions.includes("record_payout"));
export const QUEUE: Record<Queue, string> = {
  check: "To check",
  assign: "To assign",
  unpaid: "Not paid yet",
  pay: "Ready to pay out",
};
export type DashUi = {
  view: "active" | "archive" | "all";
  q: string;
  status: string;
  /** orders.stage (26_order_stage.sql) */
  stage: string;
  pay: string;
  game: string;
  team: string;
  layout: "list" | "table";
};
export const DASH0: DashUi = { view: "active", q: "", status: "", stage: "", pay: "", game: "", team: "", layout: "list" };

export function applyFilters(orders: Order[], ui: DashUi): Order[] {
  const q = ui.q.toLowerCase().trim();
  return orders.filter(
    (o) =>
      (ui.view === "all" || (ui.view === "archive") === !!o.archived) &&
      (!ui.status || o.status === ui.status) &&
      (!ui.stage || o.stage === ui.stage) &&
      (!ui.pay || o.payment_status === ui.pay) &&
      (!ui.game || o.game === ui.game) &&
      (ui.team !== "none" || !o.fulfil_team) &&
      (!q ||
        [o.code, jobRef(o.id), o.customer_name, o.discord, o.email, o.game_name, o.notes, o.assigned_name, JSON.stringify(o.items)]
          .join(" ")
          .toLowerCase()
          .includes(q)),
  );
}

export type Stat = { label: string; n: number; cls: string; status: string; pay: string; team: string };
/** `routes`: the person can give an order to a team */
export function statsOf(orders: Order[], routes: boolean): Stat[] {
  const live = orders.filter((o) => !o.archived),
    n = (f: (o: Order) => boolean) => live.filter(f).length;
  const s = (label: string, v: number, cls: string, status = "", pay = "", team = ""): Stat => ({
    label,
    n: v,
    cls,
    status,
    pay,
    team,
  });
  return [
    s(
      "Pending",
      n((o) => o.status === "pending"),
      "s-pending",
      "pending",
    ),
    s(
      "In progress",
      n((o) => o.status === "in_progress"),
      "s-in_progress",
      "in_progress",
    ),
    s(
      "Done, waiting for the client",
      n((o) => o.status === "completed" && !o.client_confirmed_at),
      "s-completed",
      "completed",
    ),
    s(
      "Done, awaiting payment",
      n((o) => o.status === "completed" && o.payment_status === "unpaid"),
      "p-unpaid",
      "completed",
      "unpaid",
    ),
    ...(routes
      ? [
          s(
            "Needs a team",
            n((o) => (o.status === "pending" || o.status === "in_progress") && !o.fulfil_team),
            "t-none",
            "",
            "",
            "none",
          ),
        ]
      : []),
  ];
}
export function kpisOf(orders: Order[]) {
  const live = orders.filter((o) => !o.archived),
    sum = (f: (o: Order) => boolean) => orders.filter(f).reduce((n, o) => n + (+o.total || 0), 0),
    c = (f: (o: Order) => boolean) => live.filter(f).length;
  return {
    pending: c((o) => o.status === "pending"),
    working: c((o) => o.status === "in_progress"),
    waiting: c((o) => o.status === "completed" && !o.client_confirmed_at),
    due: +sum((o) => o.status === "completed" && o.payment_status === "unpaid").toFixed(2),
    paid: +sum((o) => o.payment_status === "paid").toFixed(2),
  };
}

export function toCSV(orders: Order[], teams: Array<{ id: string; name: string }> = []): string {
  const cols = [
    "code",
    "created_at",
    "game_name",
    "category",
    "team",
    "team_requested",
    "customer_name",
    "discord",
    "email",
    "total",
    "status",
    "payment_status",
    "payment_plan",
    "assigned_name",
    "completed_at",
    "paid_at",
    "archived",
    "notes",
  ];
  const nm = (id: string | null | undefined) => teams.find((t) => t.id === id)?.name || "";
  const q = (v: unknown) => {
    const s = v == null ? "" : String(v);
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  return [
    [...cols, "items"].join(","),
    ...orders.map((o0) => {
      const o = { ...o0, team: nm(o0.fulfil_team), team_requested: nm(o0.requested_team) } as Record<string, unknown>;
      return [
        ...cols.map((c) => q(o[c])),
        q(
          itemsOf(o0)
            .map((i) => `${i.title} x${i.qty}`)
            .join("; "),
        ),
      ].join(",");
    }),
  ].join("\n");
}
