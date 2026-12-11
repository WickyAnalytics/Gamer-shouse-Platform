import { call } from "../rpc";

// 22_seller_market.sql: the seller marketplace. Admins run games, categories and settings; approved sellers list
// offers at their own prices; buyers pay the site first and the seller is paid after the buyer confirms.

export type MarketKind = "currency" | "item" | "account" | "topup" | "other";
export type MarketGame = { slug: string; name: string; image: string | null; active: boolean; sort: number };
export type MarketCategory = {
  id: string;
  game: string;
  name: string;
  kind: MarketKind;
  unit: string | null;
  active: boolean;
  sort: number;
};
export type MarketSettings = {
  commission_percent: number;
  protection_days: number;
  unpaid_hours: number;
  updated_at?: string;
};
export type SellerApplication = {
  id: string;
  user_id: string;
  email: string;
  name?: string | null;
  games: string[];
  sells: string;
  experience?: string | null;
  discord?: string | null;
  note?: string | null;
  status: string;
  created_at: string;
};
export type SellerAdmin = {
  user_id: string;
  name: string;
  slug: string;
  email: string;
  status: "active" | "suspended";
  status_reason: string | null;
  commission_percent: number | null;
  created_at: string;
  payout_method: string | null;
  payout_details: string | null;
  offers: number;
  sales: number;
  pending: number;
  available: number;
  paid_out: number;
};
export type ListingAdmin = {
  id: string;
  title: string;
  game: string;
  category: string;
  price: number;
  stock: number;
  status: "active" | "paused" | "hidden";
  hidden_reason: string | null;
  seller: string;
  seller_id: string;
  seller_status: string;
  updated_at: string;
};

export const KIND_NAME: Record<MarketKind, string> = {
  currency: "Currency",
  item: "Items",
  account: "Accounts",
  topup: "Top-ups & gift cards",
  other: "Other",
};

/** A message for "the SQL is not in the database yet". */
export const marketFriendly = (e: unknown) => {
  const m = (e as Error)?.message || String(e);
  return /function|does not exist|schema cache|404|relation/i.test(m)
    ? "The marketplace is not in the database yet: run supabase/22_seller_market.sql in Supabase → SQL Editor, then reload."
    : m;
};

// ── admin: games, categories, settings ──
export const saveGame = (g: { slug: string; name: string; active: boolean; sort: number; image?: string | null }) =>
  call("market_save_game", {
    p_slug: g.slug,
    p_name: g.name,
    p_active: g.active,
    p_sort: g.sort,
    p_image: g.image || null,
  });
export const saveCategory = (c: {
  id?: string | null;
  game: string;
  name: string;
  kind: MarketKind;
  unit?: string | null;
  active: boolean;
  sort: number;
}) =>
  call("market_save_category", {
    p_id: c.id || null,
    p_game: c.game,
    p_name: c.name,
    p_kind: c.kind,
    p_unit: c.unit || null,
    p_active: c.active,
    p_sort: c.sort,
  });
export const settingsGet = () => call<"market_settings_get", MarketSettings>("market_settings_get");
export const settingsSave = (s: MarketSettings) =>
  call<"market_settings_save", MarketSettings>("market_settings_save", {
    p_commission: s.commission_percent,
    p_protection_days: s.protection_days,
    p_unpaid_hours: s.unpaid_hours,
  });

// ── admin: sellers, applications, offers, payouts ──
export const sellerApplications = (status = "pending") =>
  call<"seller_applications_list", SellerApplication[] | null>("seller_applications_list", { p_status: status }).then(
    (r) => r ?? [],
  );
export const reviewSellerApplication = (id: string, decision: "approve" | "reject", note?: string | null) =>
  call("review_seller_application", { p_id: id, p_decision: decision, p_note: note || null });
export const sellersAdmin = () =>
  call<"market_sellers_admin", SellerAdmin[] | null>("market_sellers_admin").then((r) => r ?? []);
export const setSeller = (
  user: string,
  status: "active" | "suspended",
  reason?: string | null,
  commission?: number | null,
) =>
  call("market_set_seller", {
    p_user: user,
    p_status: status,
    p_reason: reason || null,
    p_commission: commission ?? null,
  });
export const recordPayout = (seller: string, method: string, reference: string, note?: string | null) =>
  call<"market_record_payout", { id: string; amount: number }>("market_record_payout", {
    p_seller: seller,
    p_method: method,
    p_reference: reference,
    p_note: note || null,
  });
export const listingsAdmin = (q = "", status = "all") =>
  call<"market_listings_admin", ListingAdmin[] | null>("market_listings_admin", { p_q: q, p_status: status }).then(
    (r) => r ?? [],
  );
export const hideListing = (id: string, hide: boolean, reason?: string | null) =>
  call("market_hide_listing", { p_id: id, p_hide: hide, p_reason: reason || null });
export const adminComplete = (order: string, note?: string | null) =>
  call("market_admin_complete", { p_order: order, p_note: note || null });
