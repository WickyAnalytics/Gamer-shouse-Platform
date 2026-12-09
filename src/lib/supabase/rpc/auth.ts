import { call } from "../rpc";
import type { Json } from "@/types/database";

// Who am I: platform admin flag, the 10_roles.sql access summary, and my role in the site's team.
export const isPlatformAdmin = () => call<"is_platform_admin", boolean | null>("is_platform_admin");
export const myAccess = <T = Json>() => call<"my_access", T | null>("my_access");
export const teamRole = (teamId: string) => call<"team_role", string | null>("team_role", { t: teamId });
