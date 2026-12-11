import type { DealState } from "@/lib/supabase/rpc/market";

export const money = (n: number | string | null | undefined) => {
  try {
    return new Intl.NumberFormat(undefined, { style: "currency", currency: "USD" }).format(+(n ?? 0));
  } catch {
    return `$${(+(n ?? 0)).toFixed(2)}`;
  }
};

/** What the seller receives for a price after the commission (rounded the way the database rounds it). */
export const sellerGets = (gross: number, pct: number) => {
  // in whole cents: Postgres round() on numeric rounds halves away from zero (0.225 → 0.23)
  const cents = Math.round(gross * 100);
  const fee = Math.round((cents * pct) / 100 + 1e-9);
  return (cents - fee) / 100;
};

export const DEAL: Record<DealState, { label: string; tone: string }> = {
  awaiting_payment: { label: "Waiting for payment", tone: "is-lv" },
  paid: { label: "Paid · deliver now", tone: "is-hot" },
  delivered: { label: "Delivered · waiting for buyer", tone: "is-p2" },
  completed: { label: "Completed", tone: "is-p1" },
  refunded: { label: "Refunded", tone: "is-lv" },
  cancelled: { label: "Cancelled", tone: "is-lv" },
};

export const DELIVERY_CHOICES: [number, string][] = [
  [15, "15 minutes"],
  [30, "30 minutes"],
  [60, "1 hour"],
  [180, "3 hours"],
  [720, "12 hours"],
  [1440, "1 day"],
  [4320, "3 days"],
];
export const REGIONS = ["Global", "NA", "EU", "KR", "Asia", "SAM", "OCE"];
