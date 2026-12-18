import type { OrderStage } from "@/lib/supabase/rpc/orders";

// One label per order stage (26_order_stage.sql). The database decides the stage; this only names it. Buyers get
// friendly words and never see internal steps (payout); staff get the working words.
type Tone = "wait" | "work" | "done" | "alert" | "end";
const TONE: Record<OrderStage, Tone> = {
  awaiting_payment: "wait",
  open: "work",
  applied: "work",
  assigned: "work",
  in_progress: "work",
  proof_review: "work",
  changes_requested: "wait",
  awaiting_customer: "wait",
  completed: "done",
  paid_out: "done",
  disputed: "alert",
  cancelled: "end",
  refunded: "end",
};
export const BUYER_STAGE: Record<OrderStage, string> = {
  awaiting_payment: "Waiting for payment",
  open: "Paid: finding a booster",
  applied: "Paid: finding a booster",
  assigned: "A booster is ready",
  in_progress: "A booster is on it",
  proof_review: "Proof under review",
  changes_requested: "Final touches",
  awaiting_customer: "Done: please confirm",
  completed: "Completed",
  paid_out: "Completed",
  disputed: "Problem reported",
  cancelled: "Cancelled",
  refunded: "Refunded",
};
export const STAFF_STAGE: Record<OrderStage, string> = {
  awaiting_payment: "Waiting for payment",
  open: "Open: no booster",
  applied: "Boosters applied",
  assigned: "Assigned",
  in_progress: "In progress",
  proof_review: "Proof to check",
  changes_requested: "Proof sent back",
  awaiting_customer: "Waiting for client",
  completed: "Client confirmed · ready to pay out",
  paid_out: "Booster paid",
  disputed: "Disputed",
  cancelled: "Cancelled",
  refunded: "Refunded",
};
export const isStage = (s: unknown): s is OrderStage => typeof s === "string" && s in TONE;

/** The order's stage as a small pill. Nothing for market orders (their stage is NULL) or before 26 is run. */
export function StageBadge({ stage, who = "buyer" }: { stage?: string | null; who?: "buyer" | "staff" }) {
  if (!isStage(stage)) return null;
  const label = (who === "staff" ? STAFF_STAGE : BUYER_STAGE)[stage];
  return (
    <span className={`ah-stage is-${TONE[stage]}`} data-stage={stage}>
      {label}
    </span>
  );
}
