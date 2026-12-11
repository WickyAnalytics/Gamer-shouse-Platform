// The only direct table reads the site makes. Each one is the exact query the old site made (legacy data.js); the
// database's row-level security decides what comes back. Lint allows `.from(` only here and in table-writes.ts.
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";
import { TEAM_SLUG } from "@/lib/site";

type DB = SupabaseClient<Database>;
type Tables = Database["public"]["Tables"];
export type Row<T extends keyof Tables> = Tables[T]["Row"];
export type Item = Row<"items">;

const must = <T>(r: { data: T | null; error: { message: string } | null }): T => {
  if (r.error) throw new Error(r.error.message);
  return r.data as T;
};
/** Reads every page of 1000 rows (PostgREST's default cap), like the old Range-header loop. */
async function allPages<T>(page: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>) {
  const out: T[] = [];
  for (let from = 0; ; from += 1000) {
    const rows = must(await page(from, from + 999)) ?? [];
    out.push(...rows);
    if (rows.length < 1000) return out;
  }
}

export type SiteTeam = Pick<Row<"teams">, "id" | "slug" | "name" | "site_url" | "code_prefix">;
export const loadTeam = async (db: DB, slug = TEAM_SLUG): Promise<SiteTeam | null> =>
  must(await db.from("teams").select("id,slug,name,site_url,code_prefix").eq("slug", slug).limit(1))?.[0] ?? null;

export type ListedTeam = Pick<Row<"teams">, "id" | "slug" | "name" | "tagline" | "description" | "logo" | "games" | "discord_invite" | "listed" | "is_host" | "site_url">;
export const loadTeams = async (db: DB): Promise<ListedTeam[]> =>
  must(await db.from("teams").select("id,slug,name,tagline,description,logo,games,discord_invite,listed,is_host,site_url").order("is_host", { ascending: false }).order("created_at")) ?? [];

export const allTeams = async (db: DB) => must(await db.from("teams").select("id,name,slug,type,is_host,listed").order("is_host", { ascending: false }).order("name")) ?? [];

/** Every catalog row of the team: site settings, games, categories, services, pages, faq … (hidden ones only for staff). */
export const loadItems = (db: DB, teamId: string): Promise<Item[]> =>
  allPages((from, to) => db.from("items").select("*").eq("team_id", teamId).order("sort_order").order("created_at").range(from, to));

export const getProfile = async (db: DB, userId: string) =>
  must(await db.from("profiles").select("display_name,discord,account_type,discord_id").eq("user_id", userId).limit(1))?.[0] ?? null;
export const myMemberships = async (db: DB, userId: string) => must(await db.from("team_members").select("team_id,role,display_name").eq("user_id", userId)) ?? [];
export const loadMembers = async (db: DB) => must(await db.from("team_members").select("*").order("created_at")) ?? [];

export const loadOrders = (db: DB) => allPages((from, to) => db.from("orders").select("*").order("created_at", { ascending: false }).range(from, to));
export const loadEvents = async (db: DB, orderId: string) => must(await db.from("order_events").select("*").eq("order_id", orderId).order("at").order("id")) ?? [];
export const loadMessages = async (db: DB, orderId: string) =>
  must(await db.from("order_messages").select("id,sender,sender_name,body,created_at").eq("order_id", orderId).order("id")) ?? [];
export const listDiscounts = async (db: DB) => must(await db.from("discount_codes").select("*").order("created_at", { ascending: false })) ?? [];

export const loadRef = async (db: DB, itemId: string) => must(await db.from("item_private").select("ref_price,ref_note").eq("item_id", itemId).limit(1))?.[0] ?? {};
export const loadRefs = async (db: DB, ids: string[]) => (ids.length ? must(await db.from("item_private").select("item_id,ref_price,ref_note").in("item_id", ids)) ?? [] : []);

export const listPlatformInvites = async (db: DB) => must(await db.from("role_invites").select("*").order("invited_at", { ascending: false })) ?? [];
export const listTeamInvites = async (db: DB, teamId?: string) => {
  let q = db.from("team_invites").select("*");
  if (teamId) q = q.eq("team_id", teamId);
  return must(await q.order("invited_at", { ascending: false })) ?? [];
};
export const auditLog = async (db: DB, limit = 100, before: number | null = null, search = "") => {
  let q = db.from("audit_log").select("*");
  if (before) q = q.lt("id", before);
  if (search) q = q.ilike("action", `*${search}*`);
  return must(await q.order("id", { ascending: false }).limit(limit)) ?? [];
};

/** Runs that have not started yet (plus flex-start runs). [] when 13_runs_checkout.sql has not been run. */
export const loadRuns = async (db: DB): Promise<Row<"runs">[]> => {
  const since = new Date(Date.now() - 3 * 3600e3).toISOString();
  const r = await db.from("runs").select("*").or(`starts_at.is.null,starts_at.gt.${since}`).order("starts_at", { ascending: true, nullsFirst: false }).limit(300);
  return r.error ? [] : (r.data ?? []);
};
export const loadRun = async (db: DB, id: string) => must(await db.from("runs").select("*").eq("id", id).limit(1))?.[0] ?? null;

export const chatMyPrefs = async (db: DB, userId: string) => {
  const r = await db.from("chat_staff_prefs").select("discord_ping,sound").eq("user_id", userId).limit(1);
  return r.error ? null : (r.data?.[0] ?? null);
};
export const chatKb = async (db: DB) => must(await db.from("chat_kb").select("*").order("sort_order").order("question")) ?? [];
export const chatCanned = async (db: DB) => must(await db.from("chat_canned").select("*").order("title")) ?? [];
export const trustSettings = async (db: DB) => must(await db.from("trust_settings").select("*"))?.[0] ?? {};

/** Marketplace games and categories (22_seller_market.sql): visitors get the shown ones, Catalog admins every one. */
export const marketGames = async (db: DB) => must(await db.from("market_games").select("*").order("sort").order("name")) ?? [];
export const marketCategories = async (db: DB) => must(await db.from("market_categories").select("*").order("sort").order("name")) ?? [];
