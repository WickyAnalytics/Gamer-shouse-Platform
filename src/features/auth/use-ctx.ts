"use client";
import { useStore } from "@/features/catalog/use-store";
import * as A from "@/lib/access";
import { useLastWorkspace } from "@/lib/workspace";
import { useAuth } from "./store";
import { useMe } from "./use-me";

/** What the signed-in person may see and do in the UI, from the access table (lib/access.ts). The database checks again. */
export type Ctx = {
  me: A.Me;
  signed: boolean;
  /** the workspaces this person has, and the one the menus show now */
  workspaces: A.Workspace[];
  ws: A.Workspace | undefined;
  admin: boolean; // edits the storefront: Catalog or Content, in the Staff workspace
  staff: boolean;
  booster: boolean;
  initial: string;
};

export function useCtx(): Ctx {
  const a = useAuth();
  const source = useStore().data?.catalog.source;
  const me = useMe();
  const signed = me.signed;
  const last = useLastWorkspace(a.session?.user.id);
  const workspaces = A.workspacesOf(me);
  const ws = last && workspaces.includes(last) ? last : workspaces[0];
  return {
    me,
    signed,
    workspaces,
    ws,
    admin: source === "db" && A.canEditSite(me) && ws === "staff",
    staff: A.isStaff(me),
    booster: A.takesJobs(me),
    initial: a.profile?.display_name || a.session?.user.email || "U",
  };
}
