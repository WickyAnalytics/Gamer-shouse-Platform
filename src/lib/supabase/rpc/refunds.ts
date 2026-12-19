import { call } from "../rpc";

// 33_refunds.sql: full refunds. A request is "pending" until the money is back: PayPal refunds are sent by the payments
// function (see lib/supabase/edge.ts paymentRefund); crypto and hand-paid orders are marked refunded by hand.
export type RefundStatus = "pending" | "done" | "failed" | "cancelled";
export type RefundRow = {
  id: string;
  order: string;
  client: string | null;
  amount: number;
  method: "paypal" | "manual";
  status: RefundStatus;
  reason: string;
  error: string | null;
  ref: string | null;
  note: string | null;
  dispute: boolean;
  requested_at: string;
  done_at: string | null;
  /** the booster was already paid: after the refund their balance goes negative */
  paid_out: boolean;
};
export const refundsAdmin = (status?: string | null) =>
  call<"refunds_admin", RefundRow[]>("refunds_admin", status && status !== "all" ? { p_status: status } : {});
export const refundRequestByCode = (code: string, reason: string) =>
  call<"refund_request_by_code", { id: string; method: string; amount: number }>("refund_request_by_code", {
    p_code: code,
    p_reason: reason,
  });
export const refundRequest = (order: string, reason: string, dispute?: string | null) =>
  call<"refund_request", { id: string; method: string; amount: number }>(
    "refund_request",
    dispute ? { p_order: order, p_reason: reason, p_dispute: dispute } : { p_order: order, p_reason: reason },
  );
export const refundCancel = (id: string) => call("refund_cancel", { p_refund: id });
export const refundComplete = (id: string, ref?: string, note?: string) =>
  call("refund_complete", { p_refund: id, ...(ref ? { p_ref: ref } : {}), ...(note ? { p_note: note } : {}) });
