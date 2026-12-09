"use client";
import { useStore } from "@/features/catalog/use-store";
import { can, isStaffAnywhere, useAuth } from "./store";

/** What the signed-in person may see and do in the UI (legacy app.js ctx() + hctx()). The database checks again. */
export type Ctx = {
  signed: boolean;
  admin: boolean; // may edit the storefront
  catalog: boolean;
  staff: boolean;
  platform: boolean;
  host: string | null;
  myTeams: string[];
  booster: boolean;
  roles: boolean;
  support: boolean;
  initial: string;
};

export function useCtx(): Ctx {
  const a = useAuth();
  const source = useStore().data?.catalog.source;
  const signed = !!a.session;
  const db = source === "db";
  return {
    signed,
    admin: signed && db && (["owner", "admin"].includes(a.role ?? "") || can(a, "catalog") || can(a, "content")),
    catalog: signed && db && can(a, "catalog"),
    staff: signed && isStaffAnywhere(a),
    platform: signed && a.isPlatform,
    host: a.team?.id ?? null,
    myTeams: a.memberships.map((m) => m.team_id),
    booster: signed && a.memberships.length > 0,
    roles: signed && !!(a.access.owner || can(a, "users") || can(a, "teams") || a.access.team_leader),
    support: signed && (can(a, "chat") || can(a, "ai_agent")),
    initial: a.profile?.display_name || a.session?.user.email || "U",
  };
}
