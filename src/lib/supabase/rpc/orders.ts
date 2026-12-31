import { call } from "../rpc";
import type { Json } from "@/types/database";
import { TEAM_SLUG } from "@/lib/site";
import { newOrderKey, saveKey } from "@/lib/order-keys";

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

/** pass = one-time anti-spam pass (08_turnstile.sql). Without one the plain v7 function is used. Returns the order code.
 *  A new private key goes with it and is saved in this browser; the database keeps its hash for a guest order (47). */
export const createOrder = async (o: NewOrder, pass: string | null = null, team = TEAM_SLUG) => {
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
  const key = newOrderKey();
  const code = await (pass
    ? call<"create_order_checked", string>("create_order_checked", { p_captcha: pass, ...base }, key)
    : call<"create_order", string>("create_order", base, key));
  saveKey(code, key);
  return code;
};
export const checkDiscount = (code: string, total?: number | null, team = TEAM_SLUG) =>
  call("check_discount", { p_team: team, p_code: code, p_total: total ?? null });
export const trackOrder = <T = Json>(code: string) => call<"track_order", T | null>("track_order", { p_code: code });
export const confirmOrder = (code: string) => call("confirm_order", { p_code: code });
export const myOrders = <T = Json>() => call<"my_orders", T[] | null>("my_orders");
export const claimOrder = (code: string) => call("claim_order", { p_code: code });

// Booster job buttons (18_lockdown.sql). Boosters can't change orders directly; these check the rules in SQL.
export const startJob = (orderId: string) => call("start_job", { p_order: orderId });
export const completeJob = (orderId: string, note?: string | null) =>
  call("complete_job", { p_order: orderId, p_note: note || null });
export const releaseJob = (orderId: string) => call("release_job", { p_order: orderId });

// Admin order actions (23_archive_only.sql, 25_admin_order_rpcs.sql). Each checks the permission in SQL, locks the order, writes an
// order event and refuses marketplace orders. The dashboard never writes status, payment, assignment or archive directly.
export const adminArchive = (orderId: string, reason?: string | null) =>
  call("admin_archive", { p_order: orderId, p_reason: reason || null });
export const adminUnarchive = (orderId: string, reason?: string | null) =>
  call("admin_unarchive", { p_order: orderId, p_reason: reason || null });
/** Orders permission. userId null = take the order off its booster (back to pending). */
export const adminAssign = (orderId: string, userId: string | null, reason?: string | null) =>
  call("admin_assign", { p_order: orderId, p_user: userId, p_reason: reason || null });
/** Payments permission. The note (how it was paid) is required. */
export const adminMarkPaid = (orderId: string, note: string) =>
  call("admin_mark_paid", { p_order: orderId, p_note: note });
export const adminCancel = (orderId: string, reason: string) =>
  call("admin_cancel", { p_order: orderId, p_reason: reason });
/** 39: an admin (Orders permission) confirms a finished order for the buyer; the reason goes into the order history. */
export const adminConfirmForBuyer = (orderId: string, reason: string) =>
  call("admin_confirm_for_buyer", { p_order: orderId, p_reason: reason });
/** 47: Orders permission. Gives a guest order to the buyer's account after checking that it is theirs. */
export const adminAttachOrder = (orderId: string, email: string, reason: string) =>
  call("admin_attach_order", { p_order: orderId, p_email: email, p_reason: reason });
export const adminReopen = (orderId: string, reason: string, status?: "pending" | "in_progress" | null) =>
  call("admin_reopen", { p_order: orderId, p_reason: reason, p_status: status || null });

// Admin check and payout (20_closeout.sql). Only an admin completes an order, after checking the booster's proof screenshots.
export type CloseoutState = {
  order_id: string;
  work_state: "none" | "submitted" | "sent_back" | "checked";
  checked: boolean;
  payout_sent: boolean;
};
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
  /** a screenshot (path) or a link to an image site (url, 51) */
  proofs: Array<{ kind: "work" | "payout"; path: string | null; url?: string | null; note: string | null; by_name: string | null; at: string }>;
  can_check: boolean;
  can_pay: boolean;
};
/** Screenshots, links to an image site (Imgur and similar), or both (51). */
export const sendJobProof = (orderId: string, paths: string[], links: string[], note?: string | null) =>
  call("send_job_proof", { p_order: orderId, p_paths: paths, p_links: links, p_note: note || null });
export type WorkHold = "paused" | "not_started";
/** 51: the booster says the work is paused or not started yet (a reason is required, the admins get an alert), or goes on. */
export const setJobHold = (orderId: string, state: WorkHold | "in_progress", reason?: string | null) =>
  call("set_job_hold", { p_order: orderId, p_state: state, p_reason: reason || null });
export const reviewOrderProof = (orderId: string, checked: boolean, note?: string | null) =>
  call("review_order_proof", { p_order: orderId, p_checked: checked, p_note: note || null });
export const sendBackProof = (orderId: string, note: string) =>
  call("send_back_proof", { p_order: orderId, p_note: note });
export const orderCloseout = (orderId: string) =>
  call<"order_closeout_get", Closeout>("order_closeout_get", { p_order: orderId });
export const closeoutStates = () =>
  call<"closeout_states", CloseoutState[] | null>("closeout_states").then((r) => r ?? []);
export const orderChat = <T = Json>(code: string) =>
  call<"order_chat", T[] | null>("order_chat", { p_code: code }).then((r) => r ?? []);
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

// ── one stage and server-decided buttons (26_order_stage.sql) ──
export const ORDER_STAGES = [
  "awaiting_payment",
  "open",
  "applied",
  "assigned",
  "in_progress",
  "proof_review",
  "changes_requested",
  "awaiting_customer",
  "completed",
  "paid_out",
  "disputed",
  "cancelled",
  "refunded",
] as const;
export type OrderStage = (typeof ORDER_STAGES)[number];
/** Staff and booster buttons: each name is listed only when its database function would accept the call right now. */
export type StaffAction =
  | "start_job"
  | "set_hold"
  | "resume"
  | "release_job"
  | "send_proof"
  | "check_proof"
  | "uncheck_proof"
  | "send_back_proof"
  | "record_payout"
  | "view_proof"
  | "mark_paid"
  | "assign"
  | "cancel"
  | "reopen"
  | "archive"
  | "unarchive"
  | "take"
  | "pass"
  | "accept"
  | "decline"
  // the job board (27_job_board.sql, rpc/jobs.ts)
  | "apply"
  | "withdraw_application"
  | "accept_application"
  | "decline_application"
  | "request_release"
  | "approve_release"
  | "reject_release"
  // 39: confirm a finished order for the buyer (admin_confirm_for_buyer)
  | "confirm_for_buyer";
/** Buyer buttons on the track page. */
export type BuyerAction = "pay" | "confirm" | "review" | "open_dispute" | "chat";
/** applicants: active applications (Orders permission only, else null); release_requested: a pending release request. */
export type OrderActions = {
  id: string;
  stage: OrderStage | null;
  actions: StaffAction[];
  applicants?: number | null;
  release_requested?: boolean;
  /** 29: when the order confirms itself (done, waiting for the client); null otherwise */
  confirm_due?: string | null;
  /** 29 (Payouts permission): why the booster can't be paid yet, e.g. waiting for the client or an open dispute */
  payout_wait?: string | null;
  /** 39 (Payments or Orders permission): the order's latest refund that was not cancelled */
  refund?: { status: "pending" | "done" | "failed"; amount: number; partial: boolean } | null;
};

/** 29_confirm_and_payout_gate.sql: confirms the orders whose protection period ended with no problem report. Anyone may
 *  call it (it only applies what is due); the pages call it before showing orders. Never fails the page: before 29 is
 *  run it simply does nothing. */
export const orderTick = () => call<"order_tick", number>("order_tick", {}).catch(() => 0);

/** One step of the client's timeline on the track page (29). */
export type TimelineStep = {
  key: "paid" | "assigned" | "in_progress" | "proof" | "confirm" | "completed";
  label: string;
  state: "done" | "now" | "todo";
  at: string | null;
};

/** Buyer: what track_order shows, plus `stage` (only for whoever may act as the client) and `actions`. */
export const orderViewCode = <T = Json>(code: string) =>
  orderTick().then(() =>
    call<
      "order_view_code",
      | (T & {
          stage: OrderStage | null;
          actions: BuyerAction[];
          timeline?: TimelineStep[] | null;
          confirm_due?: string | null;
        })
      | null
    >("order_view_code", { p_code: code }),
  );
/** Staff / booster: one order they can read today, plus stage and actions (null when they can't read it). */
export const orderView = <T = Json>(orderId: string) =>
  call<"order_view", (T & { stage: OrderStage | null; actions: StaffAction[] }) | null>("order_view", {
    p_order: orderId,
  });
/** 48: one order of a team the signed-in person leads. No client, no price, no order code. */
export type TeamOrder = {
  id: string;
  ref: string;
  game: string | null;
  game_name: string | null;
  category: string | null;
  lines: Array<{ title?: string; qty?: number; opts?: string }>;
  stage: OrderStage | null;
  archived: boolean;
  created_at: string;
  completed_at: string | null;
  booster: string | null;
  team_id: string;
  /** false: the client asked for this team and nobody accepted yet */
  accepted: boolean;
  actions: Array<Extract<StaffAction, "take" | "pass" | "accept" | "decline">>;
};
export const teamOrders = () => call<"team_orders", TeamOrder[] | null>("team_orders", {}).then((r) => r ?? []);
/** Staff / booster: stage and actions for the dashboard list (only orders the caller can read). */
export const orderViews = (ids: string[]) =>
  ids.length
    ? // the dashboard runs orderTick (29) before it loads the list, so the buttons see the same orders
      call<"order_views", OrderActions[] | null>("order_views", { p_ids: ids }).then((r) => r ?? [])
    : Promise.resolve([] as OrderActions[]);
