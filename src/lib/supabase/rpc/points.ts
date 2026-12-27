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
