// Team & roles constants and helpers (legacy roles.js).
export const PERM_INFO: [string, string, string][] = [
  ["catalog", "Catalog", "games, categories, services, prices"],
  ["content", "Content", "site texts, reviews, FAQ, showcase"],
  ["orders", "Orders", "status, assign, cancel, archive"],
  ["routing", "Routing", "take or pass orders to teams"],
  ["payments", "Payments", "mark paid / unpaid"],
  ["payouts", "Payouts", "booster payouts, house %"],
  ["reports", "Reports", "revenue and team overview"],
  ["chat", "Chat", "answer customers"],
  ["discounts", "Discounts", "discount codes"],
  ["teams", "Teams", "teams, members, booster applications"],
  ["users", "Users", "find users, support agents, suspend clients"],
  ["settings", "Settings", "Discord bot, spam protection"],
  ["ai_agent", "AI agent", "chat assistant settings (Phase 5)"],
];
export const PRESETS: [string, string, string[]][] = [
  ["full", "Full admin", PERM_INFO.map((p) => p[0])],
  ["orders", "Order manager", ["orders", "routing", "chat", "discounts"]],
  ["finance", "Finance", ["payments", "payouts", "reports"]],
  ["support", "Support", ["chat", "orders"]],
];
export const ROLE_NAME: Record<string, string> = { owner: "Owner", admin: "Admin", support: "Support agent" };

export type UserRow = {
  id: string;
  email: string;
  name?: string | null;
  discord?: string | null;
  confirmed?: boolean;
  suspended?: boolean;
  suspended_reason?: string | null;
  role?: string | null;
  preset?: string | null;
  perms?: string[] | null;
  mfa?: boolean;
  orders?: number;
  teams: { name: string; type?: string; role?: string }[];
};
export const presetName = (u: Pick<UserRow, "preset" | "perms">) =>
  PRESETS.find((p) => p[0] === u.preset)?.[1] || `${(u.perms || []).length} permissions`;

export type AuditRow = {
  id: number;
  at: string;
  actor_email?: string | null;
  action: string;
  target_type?: string | null;
  target_id?: string | null;
  before?: Record<string, unknown> | null;
  after?: Record<string, unknown> | null;
  note?: string | null;
};
/** "key: before → after" for what changed in an audit row (legacy roles.diff). */
export function diff(b: AuditRow["before"], a: AuditRow["after"]): string {
  if (!b) return JSON.stringify(a || {}).slice(0, 300);
  if (!a) return "deleted: " + JSON.stringify(b).slice(0, 280);
  const keys = [...new Set([...Object.keys(b), ...Object.keys(a)])].filter(
    (k) => JSON.stringify(b[k]) !== JSON.stringify(a[k]) && !["updated_at", "granted_at"].includes(k),
  );
  return keys.map((k) => `${k}: ${JSON.stringify(b[k])} → ${JSON.stringify(a[k])}`).join("; ").slice(0, 400);
}
const cell = (v: unknown) => {
  const s = String(v ?? "");
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
export const auditCsv = (rows: AuditRow[]) =>
  "﻿" +
  [
    ["When", "Who", "Action", "Target", "Id", "Before", "After", "Note"],
    ...rows.map((r) => [r.at, r.actor_email, r.action, r.target_type, r.target_id, JSON.stringify(r.before), JSON.stringify(r.after), r.note]),
  ]
    .map((r) => r.map(cell).join(","))
    .join("\n");
export const whenFmt = (t?: string | null) => (t ? new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "");
