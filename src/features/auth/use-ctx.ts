"use client";
import { useStore } from "@/features/catalog/use-store";
import * as A from "@/lib/access";
import { useAuth } from "./store";
import { useMe } from "./use-me";

/** What the signed-in person may see and do in the UI, from the access table (lib/access.ts). The database checks again. */
export type Ctx = {
  me: A.Me;
  signed: boolean;
  admin: boolean; // may edit the storefront
  catalog: boolean;
  staff: boolean;
  host: string | null;
  myTeams: string[];
  booster: boolean;
  initial: string;
};

export function useCtx(): Ctx {
  const a = useAuth();
  const source = useStore().data?.catalog.source;
  const me = useMe();
  const signed = me.signed;
  const db = source === "db";
  return {
    me,
    signed,
    admin: db && A.canEditSite(me),
    catalog: db && A.has(me, "catalog"),
    staff: A.isStaff(me),
    host: a.team?.id ?? null,
    myTeams: a.memberships.map((m) => m.team_id),
    booster: A.takesJobs(me),
    initial: a.profile?.display_name || a.session?.user.email || "U",
  };
}
