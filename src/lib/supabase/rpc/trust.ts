import { call } from "../rpc";
import type { Json } from "@/types/database";

// 16_trust.sql: reviews, team/booster profiles, trust settings, disputes. No table grants: definer RPCs only.
export const reviewsPublic = <R = Json>(limit = 200) => call<"reviews_public", R>("reviews_public", { p_limit: limit });
export const teamProfile = <R = Json>(slug: string) => call<"team_profile", R | null>("team_profile", { p_slug: slug });
export const boosterProfile = <R = Json>(slug: string) => call<"booster_profile", R | null>("booster_profile", { p_slug: slug });
export const boostersPublic = <R = Json>() => call<"boosters_public", R>("boosters_public");
export const profileView = (kind: "team" | "booster", slug: string) => call("profile_view", { p_kind: kind, p_slug: slug }).catch(() => null);
export const myBoosterProfile = <R = Json>() => call<"my_booster_profile", R>("my_booster_profile");
export const saveMyBoosterProfile = (p: Json) => call("save_my_booster_profile", { p });
export const setBoosterVisible = (slug: string, on: boolean) => call("set_booster_profile_visible", { p_slug: slug, p_visible: on });
export const saveTeamProfile = (teamId: string, p: Json) => call("save_team_profile", { p_team: teamId, p });
export const reviewFromChat = (thread: string, body: string, rating: number, teamId?: string | null, booster?: string | null, game?: string | null, author?: string | null) =>
  call("review_from_chat", { p_thread: thread, p_body: body, p_rating: rating, p_team: teamId || null, p_booster: booster || null, p_game: game || null, p_author: author || null });
export const adminReviewSave = (p: Json) => call("admin_review_save", { p });
export const reviewModerate = (id: string, status: string) => call("review_moderate", { p_id: id, p_status: status });
export const reviewReply = (id: string, text: string) => call("review_reply", { p_id: id, p_text: text });
export const reviewFeature = (id: string, where: string, on: boolean) => call("review_feature", { p_id: id, p_where: where, p_on: on });
export const reviewsAdmin = <R = Json>(status = "all", q = "", teamId: string | null = null) =>
  call<"reviews_admin", R>("reviews_admin", { p_status: status, p_q: q, p_team: teamId });
export const trustSettingsSave = (p: Json) => call("trust_settings_save", { p });
export const disputesAdmin = <R = Json>(status = "open") => call<"disputes_admin", R>("disputes_admin", { p_status: status });
export const resolveDispute = (id: string, resolution: string, amount?: number | null, note?: string | null) =>
  call("resolve_dispute", { p_id: id, p_resolution: resolution, p_amount: amount ?? null, p_note: note || null });
