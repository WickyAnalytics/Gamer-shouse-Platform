import { call } from "../rpc";

// 44_client_points.sql: the client's rank (from lifetime spend) and points.
export type ClientStatus = {
  spend: number;
  rank: string;
  label: string;
  rate: number;
  next_label: string | null;
  next_at: number | null;
  boosting_points: number;
  market_points: number;
  boosting_per_1000: number;
  market_per_1000: number;
  tiers: { rank: string; label: string; min_spend: number; rate: number }[];
  history: { at: string; pool: "boosting" | "market"; delta: number; note: string | null; code: string | null }[];
};
export const myClientStatus = () => call<"my_client_status", ClientStatus | null>("my_client_status");

// 45_points_at_checkout.sql: pay part of an unpaid boosting order with boosting points (the house pays; at most max_percent of the order).
export type PointsQuote = {
  can_use: boolean;
  can_release: boolean;
  balance: number;
  per_1000: number;
  max_percent: number;
  max_points: number;
  max_value: number;
  used_points: number;
  used_value: number;
  total: number;
};
export const orderPointsQuote = (code: string) => call<"order_points_quote", PointsQuote | null>("order_points_quote", { p_code: code });
export const orderUsePoints = (code: string, points: number) =>
  call<"order_use_points", PointsQuote>("order_use_points", { p_code: code, p_points: points });
export const orderPointsRelease = (code: string) => call<"order_points_release", PointsQuote>("order_points_release", { p_code: code });
