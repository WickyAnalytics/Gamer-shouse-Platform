import { call } from "../rpc";
import type { Json } from "@/types/database";

// 10_roles.sql: platform roles, permissions, invites, suspension, ownership, 2FA rule, booster applications.
export type BoosterApplication = { games: string[]; rank?: string | null; experience?: string | null; discord: string; mode: string; teamCode?: string | null; note?: string | null };

export const adminUsers = <T = Json>(q: string, filter = "all") =>
  call<"admin_users", T[] | null>("admin_users", { p_q: q || "", p_filter: filter, p_limit: 100 }).then((r) => r ?? []);
export const setPlatformRole = (user: string, role: string, perms?: string[] | null, preset?: string | null) =>
  call("set_platform_role", { p_user: user, p_role: role, p_perms: perms || null, p_preset: preset || null });
export const invitePlatformRole = (email: string, role: string, perms?: string[] | null, preset?: string | null) =>
  call("invite_platform_role", { p_email: email, p_role: role, p_perms: perms || null, p_preset: preset || null });
export const cancelPlatformInvite = (email: string) => call("cancel_platform_invite", { p_email: email });
export const setSuspended = (user: string, on: boolean, reason?: string | null) => call("set_suspended", { p_user: user, p_on: !!on, p_reason: reason || null });
export const transferOwnership = (user: string, confirmText: string) => call("transfer_ownership", { p_user: user, p_confirm: confirmText });
export const setMfaRequired = (on: boolean) => call("set_mfa_required", { p_on: !!on });
export const applyAsBooster = (a: BoosterApplication) =>
  call("apply_as_booster", {
    p_games: a.games,
    p_rank: a.rank || null,
    p_experience: a.experience || null,
    p_discord: a.discord,
    p_mode: a.mode,
    p_team_code: a.teamCode || null,
    p_note: a.note || null,
  });
export const applyAsTeam = (a: Omit<BoosterApplication, "mode" | "teamCode"> & { teamName: string; teamSize: string }) =>
  call("apply_as_team", {
    p_games: a.games,
    p_rank: a.rank || null,
    p_experience: a.experience || null,
    p_discord: a.discord,
    p_team_name: a.teamName,
    p_team_size: a.teamSize,
    p_note: a.note || null,
  });
// 42_team_applications_and_roles.sql: an admin gives the role by hand
export const makeBooster = (user: string) => call("admin_make_booster", { p_user: user });
export const makeSeller = (user: string) => call("admin_make_seller", { p_user: user });
export const withdrawApplication = () => call("withdraw_booster_application");
export const applications = <T = Json>(status = "pending") =>
  call<"booster_applications_list", T[] | null>("booster_applications_list", { p_status: status }).then((r) => r ?? []);
export const reviewApplication = (id: string, decision: string, teamId?: string | null, note?: string | null) =>
  call("review_booster_application", { p_id: id, p_decision: decision, p_team: teamId || null, p_note: note || null });
