import { call } from "../rpc";
import type { Json } from "@/types/database";
import { TEAM_SLUG } from "@/lib/site";

// Customer side of orders: only through server functions. Totals, discounts and payment status are decided in SQL.
export type NewOrder = {
  game?: string | null;
  name: string;
  discord?: string | null;
  email?: string | null;
  items: Json;
  notes?: string | null;
  plan?: string | null;
  teamCode?: string | null;
  discount?: string | null;
};

/** pass = one-time anti-spam pass (08_turnstile.sql). Without one the plain v7 function is used. Returns the order code. */
export const createOrder = (o: NewOrder, pass: string | null = null, team = TEAM_SLUG) => {
  const base = {
    p_team: team,
    p_game: o.game || null,
    p_name: o.name,
    p_discord: o.discord || null,
    p_email: o.email || null,
    p_items: o.items ?? [],
    p_notes: o.notes || null,
    p_plan: o.plan || "after",
    ...(o.teamCode ? { p_team_req: o.teamCode } : {}),
    ...(o.discount ? { p_discount: o.discount } : {}),
  };
  return pass
    ? call<"create_order_checked", string>("create_order_checked", { p_captcha: pass, ...base })
    : call<"create_order", string>("create_order", base);
};
export const checkDiscount = (code: string, total?: number | null, team = TEAM_SLUG) =>
  call("check_discount", { p_team: team, p_code: code, p_total: total ?? null });
export const trackOrder = <T = Json>(code: string) => call<"track_order", T | null>("track_order", { p_code: code });
export const confirmOrder = (code: string) => call("confirm_order", { p_code: code });
export const myOrders = <T = Json>() => call<"my_orders", T[] | null>("my_orders");
export const claimOrder = (code: string) => call("claim_order", { p_code: code });

// Booster job buttons (18_lockdown.sql). Boosters can't change orders directly; these check the rules in SQL.
export const startJob = (orderId: string) => call("start_job", { p_order: orderId });
export const completeJob = (orderId: string, note?: string | null) => call("complete_job", { p_order: orderId, p_note: note || null });
export const releaseJob = (orderId: string) => call("release_job", { p_order: orderId });

// Admin check and payout (20_closeout.sql). Only an admin completes an order, after checking the booster's proof screenshots.
export type CloseoutState = { order_id: string; work_state: "none" | "submitted" | "sent_back" | "checked"; checked: boolean; payout_sent: boolean };
export type Closeout = {
  closeout: {
    work_state: CloseoutState["work_state"];
    payee_name: string | null;
    submitted_at: string | null;
    review_note: string | null;
    checked: boolean;
    checked_by_name: string | null;
    checked_at: string | null;
    payout_sent: boolean;
    payout_by_name: string | null;
    payout_at: string | null;
    payout_amount: number | null;
    payout_method: string | null;
    payout_note: string | null;
  } | null;
  proofs: Array<{ kind: "work" | "payout"; path: string; note: string | null; by_name: string | null; at: string }>;
  can_check: boolean;
  can_pay: boolean;
};
export const submitJobProof = (orderId: string, paths: string[], note?: string | null) =>
  call("submit_job_proof", { p_order: orderId, p_paths: paths, p_note: note || null });
export const reviewOrderProof = (orderId: string, checked: boolean, note?: string | null) =>
  call("review_order_proof", { p_order: orderId, p_checked: checked, p_note: note || null });
export const sendBackProof = (orderId: string, note: string) => call("send_back_proof", { p_order: orderId, p_note: note });
export const recordPayout = (orderId: string, paths: string[], amount: number | null, method?: string | null, note?: string | null) =>
  call("record_payout", { p_order: orderId, p_paths: paths, p_amount: amount, p_method: method || null, p_note: note || null });
export const orderCloseout = (orderId: string) => call<"order_closeout_get", Closeout>("order_closeout_get", { p_order: orderId });
export const closeoutStates = () => call<"closeout_states", CloseoutState[] | null>("closeout_states").then((r) => r ?? []);
export const orderChat = <T = Json>(code: string) => call<"order_chat", T[] | null>("order_chat", { p_code: code }).then((r) => r ?? []);
export const postOrderMessage = (code: string, body: string, pass: string | null = null) =>
  pass
    ? call("post_order_message_checked", { p_captcha: pass, p_code: code, p_body: body })
    : call("post_order_message", { p_code: code, p_body: body });
export const routeOrder = (id: string, action: string, teamId?: string | null) =>
  call("route_order", { p_order: id, p_action: action, p_team: teamId || null });
export const openDispute = (code: string, reason: string, details: string) =>
  call("open_dispute", { p_code: code, p_reason: reason, p_details: details });
export const submitReview = (code: string, rating: number, body: string, booster?: string | null) =>
  call("submit_review", { p_code: code, p_rating: rating, p_body: body, p_booster: booster || null });
