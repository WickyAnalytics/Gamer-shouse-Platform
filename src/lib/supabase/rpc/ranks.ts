import { call } from "../rpc";
import type { BoosterShares } from "./money";

// 43_ranks_and_custom_links.sql: booster ranks and custom service links.
export type Rank = "pro" | "elite" | "legendary";
export const RANKS: { value: Rank; label: string }[] = [
  { value: "pro", label: "Pro" },
  { value: "elite", label: "Elite" },
  { value: "legendary", label: "Legendary" },
];
export const rankLabel = (r: string | null | undefined) => RANKS.find((x) => x.value === r)?.label ?? "Pro";

export type MyRank = { rank: Rank; percent: number; custom_percent: number };
export const myBoosterRank = () => call<"my_booster_rank", MyRank | null>("my_booster_rank");
export const boosterRankSet = (userId: string, rank: Rank) =>
  call<"booster_rank_set", BoosterShares>("booster_rank_set", { p_user: userId, p_rank: rank });
export const boosterLegendaryShareSave = (percent: number) =>
  call<"booster_legendary_share_save", BoosterShares>("booster_legendary_share_save", { p_percent: percent });

export type MyOffer = {
  id: string;
  token: string;
  title: string;
  game: string | null;
  price: number;
  status: "open" | "taken" | "cancelled" | "expired";
  expires_at: string;
  created_at: string;
  order_code: string | null;
  order_status: string | null;
  payment_status: string | null;
};
export const customOffersMine = () => call<"custom_offers_mine", MyOffer[]>("custom_offers_mine");
export const customOfferCreate = (title: string, description: string, game: string, price: number) =>
  call<"custom_offer_create", { id: string; token: string; expires_at: string }>("custom_offer_create", {
    p_title: title,
    p_description: description,
    p_game: game,
    p_price: price,
  });
export const customOfferCancel = (id: string) => call("custom_offer_cancel", { p_id: id });

export type PublicOffer = {
  title: string;
  description: string | null;
  game: string | null;
  price: number;
  booster: string;
  rank: Rank;
  state: "open" | "taken" | "cancelled" | "expired";
};
export const customOfferPublic = (token: string) => call<"custom_offer_public", PublicOffer | null>("custom_offer_public", { p_token: token });
export const customOfferAccept = (token: string, name: string, discord: string, email: string) =>
  call<"custom_offer_accept", string>("custom_offer_accept", { p_token: token, p_name: name, p_discord: discord, p_email: email });
