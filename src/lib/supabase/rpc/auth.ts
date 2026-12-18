import { call } from "../rpc";
import type { Json } from "@/types/database";

// Who am I: platform admin flag, the 10_roles.sql access summary, and my role in the site's team.
export const isPlatformAdmin = () => call<"is_platform_admin", boolean | null>("is_platform_admin");
export const myAccess = <T = Json>() => call<"my_access", T | null>("my_access");
export const teamRole = (teamId: string) => call<"team_role", string | null>("team_role", { t: teamId });

/** 30_my_context.sql: everything the site needs to know about the signed-in person, in one call. */
export type MyContext = {
  signed_in: boolean;
  user_id?: string;
  email?: string | null;
  host_team_id?: string | null;
  platform?: boolean;
  team_role?: string | null;
  access?: Json;
  memberships: Array<{ team_id: string; role: string; display_name: string | null }>;
  profile?: {
    display_name: string | null;
    discord: string | null;
    account_type: string | null;
    discord_id: string | null;
  } | null;
  /** only for people in a team or with a booster profile */
  booster?: { games: string[]; has_profile: boolean; active_jobs: number; max_jobs: number } | null;
  seller?: { status: string; display_name: string; slug: string } | null;
};
export const myContext = () => call<"my_context", MyContext>("my_context");
