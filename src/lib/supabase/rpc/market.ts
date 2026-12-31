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
// 53: seller ranks. The rank comes from the completed sales of the last 60 days and moves by itself.
export type SellerRankKey = "bronze" | "silver" | "gold" | "ruby" | "diamond";
export const RANK_NAME: Record<SellerRankKey, string> = {
  bronze: "Bronze",
  silver: "Silver",
  gold: "Gold",
  ruby: "Ruby",
  diamond: "Diamond",
};
export type SellerRankRow = {
  rank: SellerRankKey;
  min_sales: number;
  commission_percent: number;
  fee_percent: number;
  fee_fixed: number;
};
export type SellerRankNow = Omit<SellerRankRow, "min_sales"> & { sales_60: number };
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
  rank?: SellerRankNow;
  /** what a payout of everything available costs now */
  payout_fee?: number;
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
export const ranksGet = () => call<"seller_ranks_get", SellerRankRow[]>("seller_ranks_get");
export const ranksSave = (ranks: SellerRankRow[]) =>
  call<"seller_ranks_save", SellerRankRow[]>("seller_ranks_save", { p_ranks: ranks });
/** `amount`: what was sent, after the fee. The database refuses when it is not the right amount any more. */
export const paySeller = (seller: string, amount: number, method: string, reference: string, note?: string | null) =>
  call<"market_pay_seller", { id: string; amount: number; gross: number; fee: number }>("market_pay_seller", {
    p_seller: seller,
    p_expected: amount,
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

// ── the seller's own side ──
export type MyListing = {
  id: string;
  category_id: string;
  category: string;
  game: string;
  game_name: string;
  unit: string | null;
  title: string;
  description: string | null;
  price: number;
  stock: number;
  min_qty: number;
  max_qty: number | null;
  delivery_minutes: number | null;
  region: string | null;
  status: "active" | "paused" | "hidden";
  hidden_reason: string | null;
  updated_at: string;
};
export type MySeller = {
  application: {
    id: string;
    status: "pending" | "approved" | "rejected" | "withdrawn";
    decision_note: string | null;
    created_at: string;
    decided_at: string | null;
  } | null;
  seller: {
    display_name: string;
    slug: string;
    status: "active" | "suspended";
    status_reason: string | null;
    payout_method: string | null;
    payout_details: string | null;
    created_at: string;
    commission_percent: number;
    /** an admin gave this seller a commission of their own */
    own_commission?: boolean;
    rank?: SellerRankNow;
    payout_fee?: number;
  } | null;
  ranks?: SellerRankRow[];
  protection_days: number;
  listings: MyListing[];
  balance: { pending: number; available: number; paid_out: number };
};
export type DealState = "awaiting_payment" | "paid" | "delivered" | "completed" | "refunded" | "cancelled";
export type SellerSale = {
  order: string;
  code: string;
  game_name: string | null;
  items: { title: string; qty: number; price: number; unit?: string | null; category?: string }[];
  notes: string | null;
  buyer: string;
  state: DealState;
  qty: number;
  unit_price: number;
  gross: number;
  commission: number;
  /** 54: sent back to the buyer; commission and seller_amount are already worked out from the rest */
  refunded?: number;
  seller_amount: number;
  delivered_at: string | null;
  delivery_note: string | null;
  release_after: string | null;
  completed_at: string | null;
  paid_out: boolean;
  created_at: string;
  dispute: boolean;
  messages: { sender: "client" | "team" | "seller"; name: string | null; body: string; at: string }[];
};
export type ListingInput = {
  id?: string | null;
  category: string;
  title: string;
  description?: string | null;
  price: number;
  stock: number;
  min_qty: number;
  max_qty?: number | null;
  delivery_minutes?: number | null;
  region?: string | null;
  status: "active" | "paused";
};

export const applyAsSeller = (a: {
  games: string[];
  sells: string;
  experience?: string | null;
  discord: string;
  note?: string | null;
}) =>
  call("apply_as_seller", {
    p_games: a.games,
    p_sells: a.sells,
    p_experience: a.experience || null,
    p_discord: a.discord,
    p_note: a.note || null,
  });
export const withdrawSellerApplication = () => call("withdraw_seller_application");
export const mySeller = () => call<"my_seller", MySeller>("my_seller");
export const saveSellerProfile = (name: string, method: string, details: string) =>
  call("seller_save_profile", {
    p_display_name: name,
    p_payout_method: method || null,
    p_payout_details: details || null,
  });
export const saveListing = (l: ListingInput) =>
  call<"seller_save_listing", string>("seller_save_listing", {
    p_id: l.id || null,
    p_category: l.category,
    p_title: l.title,
    p_description: l.description || null,
    p_price: l.price,
    p_stock: l.stock,
    p_min_qty: l.min_qty,
    p_max_qty: l.max_qty ?? null,
    p_delivery_minutes: l.delivery_minutes ?? null,
    p_region: l.region || null,
    p_status: l.status,
  });
export const removeListing = (id: string) => call("seller_remove_listing", { p_id: id });
export const sellerSales = (state: "open" | "all" | DealState = "open") =>
  call<"seller_orders", SellerSale[] | null>("seller_orders", { p_state: state }).then((r) => r ?? []);
export const sellerMessage = (order: string, body: string) => call("seller_message", { p_order: order, p_body: body });
export const sellerDeliver = (order: string, note?: string | null) =>
  call("seller_deliver", { p_order: order, p_note: note || null });

/** "30 min", "2 h", "3 days" for a delivery time in minutes. */
export const deliveryText = (m: number | null | undefined) =>
  !m
    ? ""
    : m < 60
      ? `${m} min`
      : m < 1440
        ? `${Math.round(m / 60)} h`
        : `${Math.round(m / 1440)} day${m >= 2880 ? "s" : ""}`;

// ─── buyers ─────────────────────────────────────────────────────────────────────────────────────────────────────
export type MarketOffer = {
  id: string;
  game: string;
  game_name: string;
  category_id: string;
  category: string;
  kind: MarketKind;
  unit: string | null;
  title: string;
  description: string | null;
  price: number;
  stock: number;
  min_qty: number;
  max_qty: number;
  delivery_minutes: number | null;
  region: string | null;
  seller: { name: string; slug: string; since: string; sales: number };
};
/** The marketplace side of one of the buyer's own orders (null when it is not theirs or not a marketplace order). */
export type MarketOrder = {
  state: DealState;
  qty: number;
  unit_price: number;
  gross: number;
  seller: string | null;
  delivered_at: string | null;
  delivery_note: string | null;
  release_after: string | null;
  completed_at: string | null;
};
export const isMarketCode = (code: string) => /^MK-/i.test(code.trim());

export const marketOffers = (game?: string | null) =>
  call<"market_offers", MarketOffer[]>("market_offers", { p_game: game || null }).then((r) => r ?? []);
export const marketBuy = (b: {
  pass: string | null;
  listing: string;
  qty: number;
  name: string;
  discord?: string | null;
  notes?: string | null;
}) =>
  call<"market_buy", string>("market_buy", {
    p_captcha: b.pass,
    p_listing: b.listing,
    p_qty: b.qty,
    p_name: b.name,
    p_discord: b.discord || null,
    p_notes: b.notes || null,
  });
export const marketCancelUnpaid = (code: string) => call("market_cancel_unpaid", { p_code: code });
export const marketConfirm = (code: string) => call("market_confirm", { p_code: code });
export const marketOrder = (code: string) => call<"market_order", MarketOrder | null>("market_order", { p_code: code });
