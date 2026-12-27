import { call } from "../rpc";

// 40_booster_share_and_money.sql: the booster's share of a boosting order and the bulk "Confirm for buyer".
export type BoosterShares = {
  default_percent: number;
  legendary_percent?: number;
  can_edit_default: boolean;
  can_edit_boosters: boolean;
  boosters: { user_id: string; name: string; percent: number | null; rank?: "pro" | "elite" | "legendary" }[];
};
export type WaitingOrder = { id: string; code: string; completed_at: string; total: number; due: string };

export const boosterSharesAdmin = () => call<"booster_shares_admin", BoosterShares>("booster_shares_admin");
export const boosterShareDefaultSave = (percent: number) =>
  call<"booster_share_default_save", BoosterShares>("booster_share_default_save", { p_percent: percent });
/** null = back to the default share. */
export const boosterShareSet = (userId: string, percent: number | null) =>
  call<"booster_share_set", BoosterShares>("booster_share_set", { p_user: userId, p_percent: percent as number });
export const confirmWaiting = () => call<"confirm_waiting", WaitingOrder[]>("confirm_waiting");
export const adminConfirmForBuyerBulk = (orderIds: string[], reason: string) =>
  call("admin_confirm_for_buyer_bulk", { p_orders: orderIds, p_reason: reason });
