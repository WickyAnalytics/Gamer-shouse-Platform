import { call } from "../rpc";
import type { Json } from "@/types/database";

// Team hub (06_payouts.sql). The database splits all money; the browser only previews.
export type BoosterInput = { id?: string | null; name: string; email?: string | null; method?: string | null; active?: boolean };
export type SplitInput = { runs: number; seats?: number | null; mode: string; leftover: string; house?: number | string | null; run_type?: string | null; source?: string | null };

export const ledger = <T = Json>(teamId: string) => call<"team_ledger", T[] | null>("team_ledger", { p_team: teamId }).then((r) => r ?? []);
export const balances = <T = Json>(teamId: string) => call<"team_balances", T[] | null>("team_balances", { p_team: teamId }).then((r) => r ?? []);
export const batches = <T = Json>(teamId: string) => call<"team_batches", T[] | null>("team_batches", { p_team: teamId }).then((r) => r ?? []);
export const saveBooster = (teamId: string, b: BoosterInput) =>
  call("booster_save", { p_team: teamId, p_id: b.id || null, p_name: b.name, p_email: b.email || "", p_method: b.method || "", p_active: b.active !== false });
export const deleteBooster = (id: string) => call("booster_delete", { p_id: id });
export const setSplit = (orderId: string, s: SplitInput) =>
  call("set_order_split", {
    p_order: orderId,
    p_runs: s.runs,
    p_seats: s.seats || 0,
    p_mode: s.mode,
    p_leftover: s.leftover,
    p_house: s.house === "" || s.house == null ? null : +s.house,
    p_run_type: s.run_type || "",
    p_source: s.source || "",
  });
export const saveShares = (orderId: string, shares: Json) => call("save_shares", { p_order: orderId, p_shares: shares });
export const bulkAssign = (orders: string[], boosters: string[]) => call("bulk_assign", { p_orders: orders, p_boosters: boosters });
export const joinOrder = (orderId: string, done: number) => call("join_order", { p_order: orderId, p_done: done });
export const lockSplit = (orderId: string, lock: boolean) => call("lock_split", { p_order: orderId, p_lock: lock });
export const makeBatch = (teamId: string, boosters: string[], fx: number, feePct?: number | null, note?: string | null) =>
  call("make_payout_batch", { p_team: teamId, p_boosters: boosters, p_fx: fx, p_fee_percent: feePct || 0, p_note: note || "" });
export const setLineFee = (batch: string, booster: string, fee: number) => call("set_line_fee", { p_batch: batch, p_booster: booster, p_fee: fee });
export const overview = <T = Json>() => call<"platform_overview", T>("platform_overview");
export const importLedger = (teamId: string, game: string, rows: Json) => call("import_ledger", { p_team: teamId, p_game: game, p_rows: rows });
export const setTeamHouse = (teamId: string, pct: number) => call("set_team_house", { p_team: teamId, p_percent: pct });
