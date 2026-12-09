// Support inbox helpers (legacy support.js).
export const STATUS: Record<string, string> = { ai: "Assistant", waiting: "Waiting for human", assigned: "Assigned", resolved: "Resolved" };
export const FILTERS: [string, string][] = [["open", "Open"], ["waiting", "Waiting"], ["mine", "Mine"], ["ai", "Assistant"], ["resolved", "Resolved"], ["all", "All"]];
export const day = (t?: string | null) => (t ? new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "");
export const ago = (t?: string | null) => {
  if (!t) return "";
  const m = Math.max(0, Math.round((Date.now() - Date.parse(t)) / 60000));
  return m < 1 ? "just now" : m < 60 ? `${m} min` : m < 1440 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${Math.floor(m / 1440)} d`;
};
export const missing = (e: unknown) =>
  /function|does not exist|schema cache|404|relation/i.test((e as Error)?.message || "")
    ? "Run supabase/14_support_chat.sql in Supabase → SQL Editor, then reload."
    : (e as Error)?.message || String(e);

export type Thread = {
  id: string;
  status: string;
  client: string;
  unread?: number;
  last_message_at?: string;
  waiting_since?: string | null;
  assigned_name?: string | null;
  assigned_to?: string | null;
  left?: string | null;
  game?: string | null;
  cart_value?: number | null;
  order?: string | null;
  signed_in?: boolean;
  lang?: string;
  preview?: string;
};
export type Msg = {
  role: string;
  name?: string | null;
  body: string;
  at: string;
  meta?: { cards?: Card[] } | null;
};
export type Card = { type?: string; code?: string; title?: string; options_text?: string; quote_only?: boolean; qty?: number; unit_price?: number; total?: number; discount?: string | null };
export type OpenChat = {
  thread: {
    id: string; status: string; guest_name?: string | null; guest_email?: string | null; client_id?: string | null; assigned_to?: string | null;
    assigned_name?: string | null; lang?: string; rating?: number | null; rating_note?: string | null; cost_usd?: number | string;
    leave_via?: string | null; leave_contact?: string | null; page?: string | null; cart_value?: number | null; cart?: { id?: string; qty?: number; run?: unknown }[] | null;
  };
  messages: Msg[];
  game_name?: string | null;
  profile?: { name?: string; discord?: string } | null;
  order?: string | null;
  orders?: { code: string; game?: string; status: string; payment: string; total: number }[];
};
export type Transcript = { id: string; client?: string; email?: string; status?: string; rating?: number | null; created_at?: string; messages: Msg[] };

const cell = (v: unknown) => {
  let s = String(v ?? "");
  if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; // spreadsheet formula guard
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
export function transcriptsCsv(list: Transcript[]): string {
  const rows: unknown[][] = [["chat", "client", "email", "status", "rating", "time", "role", "name", "message"]];
  for (const t of list) for (const m of t.messages) rows.push([t.id, t.client, t.email, t.status, t.rating ?? "", m.at, m.role, m.name ?? "", m.body]);
  return rows.map((r) => r.map(cell).join(",")).join("\r\n");
}
export const transcriptText = (t: Transcript) =>
  [`Chat ${t.id}`, `Client: ${t.client || ""} ${t.email || ""}`, `Started: ${t.created_at}`, "", ...t.messages.map((m) => `[${m.at}] ${m.role}${m.name ? ` (${m.name})` : ""}: ${m.body}`)].join("\n");
export function downloadFile(name: string, text: string, type: string) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type }));
  a.download = name;
  document.body.append(a);
  a.click();
  setTimeout(() => {
    URL.revokeObjectURL(a.href);
    a.remove();
  }, 500);
}
