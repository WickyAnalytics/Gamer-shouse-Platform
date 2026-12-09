"use client";
// The storefront editors' saves (legacy data.js createItem/updateItem/… with the site's team filled in).
// They go through the one fenced file of direct table writes; row-level security decides who may save.
import { supabase } from "@/lib/supabase/client";
import * as W from "@/lib/supabase/table-writes";
import { uploadFile as upload } from "@/lib/supabase/storage";
import type { Database, Json } from "@/types/database";
import { useAuth } from "@/features/auth/store";

const teamId = () => {
  const t = useAuth.getState().team;
  if (!t) throw new Error("This site's team was not found. Run supabase/02_first_team.sql.");
  return t.id;
};
export const createItem = (kind: string, data: unknown, sortOrder = 0) =>
  W.createItem(supabase(), teamId(), kind, data as Json, sortOrder);
export const updateItem = (id: string, patch: Database["public"]["Tables"]["items"]["Update"]) =>
  W.updateItem(supabase(), id, patch);
export const deleteItem = (id: string) => W.deleteItem(supabase(), id);
export const deleteItems = (ids: string[]) => W.deleteItems(supabase(), ids);
export const bulkInsert = (rows: Array<{ kind: string; data: unknown; sort_order?: number }>) =>
  W.bulkInsert(
    supabase(),
    teamId(),
    rows.map((r) => ({ ...r, data: r.data as Json })),
  );
export const saveRef = (itemId: string, ref: { ref_price?: number | null; ref_note?: string | null }) =>
  W.saveRef(supabase(), itemId, ref);
export const saveDiscount = (row: {
  code: string;
  percent: number;
  max_uses: number | null;
  min_total: number | null;
}) => W.saveDiscount(supabase(), teamId(), row);
export const updateDiscount = (id: string, patch: { active: boolean }) => W.updateDiscount(supabase(), id, patch);
export const deleteDiscount = (id: string) => W.deleteDiscount(supabase(), id);
/** Pictures and short videos for the editor (Storage bucket "site", the team's folder by default). */
export const uploadFile = (file: File, folder?: string) => upload(supabase(), file, folder || teamId());

// orders: the staff dashboard (status, manual payment marks, notes, assignment). Row rules = team staff only.
type OrderPatch = Database["public"]["Tables"]["orders"]["Update"];
export const updateOrder = (id: string, patch: OrderPatch) => W.updateOrder(supabase(), id, patch);
export const deleteOrder = (id: string) => W.deleteOrder(supabase(), id);
export const postStaffMessage = (order: { id: string; team_id: string }, body: string) =>
  W.postStaffMessage(supabase(), order, body, useAuth.getState().name || "Team");

// support knowledge base and canned replies (chat staff; row rules decide)
export type { KbRow } from "@/lib/supabase/table-writes";
export const chatKbSave = (row: W.KbRow) => W.chatKbSave(supabase(), row);
export const chatKbDelete = (id: string) => W.chatKbDelete(supabase(), id);
export const chatCannedSave = (row: { id?: string | null; title: string; body: string }) => W.chatCannedSave(supabase(), row);
export const chatCannedDelete = (id: string) => W.chatCannedDelete(supabase(), id);
