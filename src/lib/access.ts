// What an account may do, worked out from its active permissions and teams (never from the stored role name).
// Pure functions, unit tested. The page only hides buttons with them; the database checks everything again.
export type Me = {
  signed: boolean;
  /** is_platform_admin: the owner or an admin with full access */
  isPlatform: boolean;
  /** the role that works now (my_access().role): user | support | admin | owner */
  role?: string | null;
  owner?: boolean;
  activePerms: readonly string[];
  memberships: ReadonlyArray<{ role: string }>;
};

export const CANT_BUY = "Booster accounts can’t buy. To place an order, use a separate client account.";

/** Boosters don't buy (46_roles_money_and_permissions.sql). The owner and admins may still place a test order. */
export const canBuy = (me: Me): boolean =>
  !me.signed ||
  me.isPlatform ||
  !!me.owner ||
  ["owner", "admin"].includes(me.role ?? "") ||
  !me.memberships.some((m) => m.role === "booster");

/** Splits, finalizing and payout batches belong to the Payouts permission, not to a team role. */
export const canPayBoosters = (me: Me): boolean => me.signed && (me.isPlatform || me.activePerms.includes("payouts"));
