// FENCED: the old site's direct table saves, kept as they were (george's decision, 2026-12-08, see
// docs/MIGRATION_NOTES.md). Each is guarded by row-level security policies in supabase/01–16, exactly as before.
// None of them sets a price the client pays, an order total, an online payment status or a permission.
// Only the files allow-listed in eslint.config.mjs may import this module; lint fails everywhere else.
// Moving these to RPCs would be supabase/18_*.sql (not done; ask first).
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database, Json } from "@/types/database";

type DB = SupabaseClient<Database>;
type T = Database["public"]["Tables"];
const ok = <R>(r: { data: R | null; error: { message: string } | null }) => {
  if (r.error) throw new Error(r.error.message);
  return r.data as R;
};

// items: storefront editing (site settings, games, categories, services, pages, faq …)
export const createItem = async (db: DB, teamId: string, kind: string, data: Json, sortOrder = 0, visible = true) =>
  ok(await db.from("items").insert({ team_id: teamId, kind, data, sort_order: sortOrder, visible }).select())?.[0];
export const updateItem = async (db: DB, id: string, patch: T["items"]["Update"]) => ok(await db.from("items").update(patch).eq("id", id).select())?.[0];
export const deleteItem = async (db: DB, id: string) => ok(await db.from("items").delete().eq("id", id));
export const deleteItems = async (db: DB, ids: string[]) => (ids.length ? ok(await db.from("items").delete().in("id", ids)) : null);
export const bulkInsert = async (db: DB, teamId: string, rows: Array<{ kind: string; data: Json; sort_order?: number; visible?: boolean }>) =>
  ok(await db.from("items").insert(rows.map((r) => ({ team_id: teamId, visible: true, ...r }))));

// orders: only the internal notes are written directly. Status, payment, assignment and archive go through the admin_* functions
// (supabase/23, 25; src/lib/supabase/rpc/orders.ts), and orders are never deleted. The database enforces this too.
export const saveOrderNotes = async (db: DB, id: string, staffNotes: string) => {
  const rows = ok(await db.from("orders").update({ staff_notes: staffNotes }).eq("id", id).select());
  if (!rows?.length) throw new Error("You don’t have permission to change this order.");
  return rows[0];
};
export const postStaffMessage = async (db: DB, order: { id: string; team_id: string }, body: string, senderName: string) =>
  ok(await db.from("order_messages").insert({ order_id: order.id, team_id: order.team_id, sender: "team", sender_name: senderName || "Team", body }));

// discount codes (team admins)
export const saveDiscount = async (db: DB, teamId: string, row: Omit<T["discount_codes"]["Insert"], "team_id">) =>
  ok(await db.from("discount_codes").insert({ ...row, team_id: teamId }));
export const updateDiscount = async (db: DB, id: string, patch: T["discount_codes"]["Update"]) => ok(await db.from("discount_codes").update(patch).eq("id", id));
export const deleteDiscount = async (db: DB, id: string) => ok(await db.from("discount_codes").delete().eq("id", id));

// competitor reference prices (catalog admins, private table)
export const saveRef = async (db: DB, itemId: string, { ref_price, ref_note }: { ref_price?: number | null; ref_note?: string | null }) =>
  ok(
    await db
      .from("item_private")
      .upsert({ item_id: itemId, ref_price: ref_price ?? null, ...(ref_note !== undefined ? { ref_note: ref_note || null } : {}) }, { onConflict: "item_id" }),
  );

// support knowledge base and canned replies (chat staff)
export type KbRow = { id?: string | null; question: string; answer: string; visible?: boolean; sort_order?: number | string };
export const chatKbSave = async (db: DB, row: KbRow) => {
  const body = { question: row.question, answer: row.answer, visible: row.visible !== false, sort_order: +(row.sort_order ?? 0) || 0 };
  return row.id
    ? ok(await db.from("chat_kb").update({ ...body, updated_at: new Date().toISOString() }).eq("id", row.id))
    : ok(await db.from("chat_kb").insert(body));
};
export const chatKbDelete = async (db: DB, id: string) => ok(await db.from("chat_kb").delete().eq("id", id));
export const chatCannedSave = async (db: DB, row: { id?: string | null; title: string; body: string }) =>
  row.id
    ? ok(await db.from("chat_canned").update({ title: row.title, body: row.body }).eq("id", row.id))
    : ok(await db.from("chat_canned").insert({ title: row.title, body: row.body }));
export const chatCannedDelete = async (db: DB, id: string) => ok(await db.from("chat_canned").delete().eq("id", id));
