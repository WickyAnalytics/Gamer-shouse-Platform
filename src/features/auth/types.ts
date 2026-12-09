import type { Json } from "@/types/database";

/** my_access() (10_roles.sql). What this account may do; the database enforces all of it, the site only hides buttons. */
export type Access = {
  role?: string | null;
  stored_role?: string | null;
  perms?: string[];
  active_perms?: string[];
  full_admin?: boolean;
  owner?: boolean;
  can_view_orders?: boolean;
  team_leader?: boolean;
  suspended?: boolean;
  mfa_required?: boolean;
  aal?: string | null;
  mfa_ok?: boolean;
  needs_mfa?: boolean;
  email_confirmed?: boolean;
  application?: { status?: string; [k: string]: Json | undefined } | null;
};
export type Membership = { team_id: string; role: string; display_name: string | null };
export type Profile = {
  display_name: string | null;
  discord: string | null;
  account_type: string | null;
  discord_id: string | null;
};

/** The 13 permissions (10_roles.sql perm_list). */
export const PERMS = [
  "catalog",
  "orders",
  "routing",
  "payments",
  "payouts",
  "chat",
  "users",
  "teams",
  "discounts",
  "content",
  "settings",
  "ai_agent",
  "reports",
] as const;
export type Perm = (typeof PERMS)[number] | (string & {});
