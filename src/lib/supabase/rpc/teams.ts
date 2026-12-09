import { call } from "../rpc";
import type { Json } from "@/types/database";

export type TeamInput = { name: string; tagline?: string | null; description?: string | null; logo?: string | null; games?: string[]; discord_invite?: string | null; listed?: boolean };

export const saveTeam = (id: string | null, d: TeamInput) =>
  call("save_team", {
    p_id: id || null,
    p_name: d.name,
    p_tagline: d.tagline || null,
    p_description: d.description || null,
    p_logo: d.logo || null,
    p_games: d.games ?? [],
    p_invite: d.discord_invite || null,
    p_listed: d.listed !== false,
  });
export const deleteTeam = (id: string) => call("delete_team", { p_id: id });
export const webhookStatus = (teamId: string) => call("webhook_status", { p_team: teamId });
export const setWebhook = (url: string, teamId: string) => call("set_team_webhook", { p_team: teamId, p_url: url });
export const testDiscord = (teamId: string) => call("test_discord", { p_team: teamId });
export const updateTeam = (name: string, siteUrl: string, teamId: string) =>
  call("update_team_settings", { p_team: teamId, p_name: name, p_site_url: siteUrl });
/** Owners are added directly; other roles get an invite (falls back to a direct add on databases without invites). */
export const addMember = async (email: string, role: string, name: string, teamId: string): Promise<"added" | Json> => {
  if (role === "owner") return call("add_team_member", { p_team: teamId, p_email: email, p_role: role, p_name: name }).then(() => "added" as const);
  try {
    return await call("invite_team_member", { p_team: teamId, p_email: email, p_role: role, p_name: name || null });
  } catch (e) {
    if (/invite_team_member|schema cache|does not exist/i.test((e as Error).message))
      return call("add_team_member", { p_team: teamId, p_email: email, p_role: role, p_name: name }).then(() => "added" as const);
    throw e;
  }
};
export const removeMember = (userId: string, teamId: string) => call("remove_team_member", { p_team: teamId, p_user: userId });
export const cancelTeamInvite = (teamId: string, email: string) => call("cancel_team_invite", { p_team: teamId, p_email: email });
// Discord (07_codes_discord.sql)
export const teamByCode = <T = Json>(code: string) => call<"team_by_code", T | null>("team_by_code", { p_code: code });
export const discordStatus = (teamId: string) => call("discord_status", { p_team: teamId });
export const setTeamCode = (code: string, teamId: string) => call("set_team_code", { p_team: teamId, p_code: code || "" });
export const setTeamChannel = (channel: string, teamId: string) => call("set_team_channel", { p_team: teamId, p_channel: channel || "" });
export const setMyDiscordId = (id: string) => call("set_my_discord_id", { p_id: id || "" });
export const setDiscordBot = (url: string, secret: string) => call("set_discord_bot", { p_url: url || "", p_secret: secret || "" });
export const discordBotStatus = () => call("discord_bot_status", {});
