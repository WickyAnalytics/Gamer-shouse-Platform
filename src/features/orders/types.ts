import type { BuyerAction, OrderStage, TimelineStep } from "@/lib/supabase/rpc/orders";
// Shapes returned by track_order / my_orders / order_chat / order_payments (04–17 SQL). The database decides every
// field; the browser only shows them.
import type { PayButtonsConfig } from "@/features/payments/PayButtons";

export type OrderStatus = "pending" | "in_progress" | "completed" | "cancelled";
export type PayStatus = "unpaid" | "paid" | "refunded";
export type OrderItemView = { title: string; qty: number; price?: number | null; opts?: string | null };
export type OrderPay = {
  config?: PayButtonsConfig & { manual?: boolean; manual_text?: string | null };
  can_pay?: boolean;
  amount?: number | string | null;
  payments?: Array<{ provider: string; status: string; amount: number | string; test?: boolean }>;
};
export type ClientOrder = {
  code: string;
  /** 47: only the code was given. The answer holds the game, the stage and the dates, nothing else below. */
  limited?: boolean;
  has_account?: boolean;
  /** 47: signed in with the confirmed e-mail of this guest order: it can go to the account */
  can_claim?: boolean;
  /** the order belongs to the signed-in account */
  mine?: boolean;
  game?: string | null;
  status: OrderStatus;
  payment_status: PayStatus;
  payment_plan?: string | null;
  assigned_name?: string | null;
  client_confirmed_at?: string | null;
  items?: OrderItemView[] | null;
  total?: number | string | null;
  discount_percent?: number | null;
  discount_code?: string | null;
  category?: string | null;
  team?: string | null;
  team_confirmed?: boolean;
  created_at?: string;
  completed_at?: string | null;
  pay?: OrderPay | null;
  can_act?: boolean;
  can_review?: boolean;
  can_dispute?: boolean;
  /** 26_order_stage.sql (order_view_code): the stage (only for whoever may act as the client) and the buyer's buttons */
  stage?: OrderStage | null;
  actions?: BuyerAction[];
  /** 29_confirm_and_payout_gate.sql (order_view_code, client only): the steps of the order, and when it confirms itself */
  timeline?: TimelineStep[] | null;
  confirm_due?: string | null;
  review?: { rating: number; body: string; status: string } | null;
  dispute?: { status: string; resolution?: string | null; amount?: number | string | null } | null;
  boosters?: Array<{ slug: string; name: string }> | null;
};
export type ChatMsg = {
  sender: string;
  name?: string | null;
  sender_name?: string | null;
  body: string;
  at?: string;
  created_at?: string;
};

export const STATUS: Record<OrderStatus, string> = {
  pending: "Pending",
  in_progress: "In progress",
  completed: "Completed",
  cancelled: "Cancelled",
};
export const PAY: Record<PayStatus, string> = { unpaid: "Unpaid", paid: "Paid", refunded: "Refunded" };
export const fmt = (t?: string | null) =>
  t ? new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "";
export function ago(t: string) {
  const s = Math.max(0, (Date.now() - +new Date(t)) / 1000);
  return s < 60
    ? "just now"
    : s < 3600
      ? `${Math.floor(s / 60)} min ago`
      : s < 86400
        ? `${Math.floor(s / 3600)} h ago`
        : `${Math.floor(s / 86400)} d ago`;
}
