import { call } from "../rpc";

// 51: the payment list. Everything a booster can be paid for now, paid in one go. The database checks every order again.
export type PayOrder = {
  id: string;
  code: string;
  ref: string;
  game: string | null;
  service: string | null;
  completed_at: string | null;
  amount: number;
  /** the signed-in admin did this work or bought this order: somebody else pays it */
  own: boolean;
};
export type PayBooster = {
  user_id: string;
  name: string;
  total: number | null;
  orders: PayOrder[];
  /** finished work that can't be paid yet (the client has not confirmed, an open report, a refund) */
  waiting: number;
  waiting_total: number;
};
export type BoosterPayment = {
  id: string;
  code: string;
  name: string | null;
  amount: number;
  orders: number;
  method: string | null;
  note: string | null;
  by: string | null;
  at: string;
};
export type PayoutList = { boosters: PayBooster[]; recent: BoosterPayment[] };

export const payoutList = () => call<"payout_list", PayoutList>("payout_list");
/** total = the sum the admin saw. The payment stops when it changed meanwhile. */
export const payBooster = (p: {
  user: string;
  orders: string[];
  total: number;
  paths: string[];
  method?: string;
  note?: string;
}) =>
  call<"pay_booster", { code: string; amount: number; orders: number }>("pay_booster", {
    p_user: p.user,
    p_orders: p.orders,
    p_total: p.total,
    p_paths: p.paths,
    p_method: p.method || null,
    p_note: p.note || null,
  });
