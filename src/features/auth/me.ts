import type { QueryClient } from "@tanstack/react-query";
import * as reads from "@/lib/supabase/table-reads";
import { supabase } from "@/lib/supabase/client";
import { isPlatformAdmin, myAccess, myContext, teamRole, type MyContext } from "@/lib/supabase/rpc/auth";
import { forgetChat } from "@/features/chat/widget/state";
import type { Access, Membership, Profile } from "./types";

// "Who am I" (Phase 5, A1–A3). One server answer, cached under one TanStack Query key, mirrored into the auth store
// (which the whole site reads through useAuth/useCtx). The database enforces every permission; this only feeds the UI.

/** The one query key for the signed-in person. Invalidate it after anything that can change roles or access. */
export const meKey = (uid: string | null | undefined) => ["me", uid ?? "none"] as const;

export type Me = {
  isPlatform: boolean;
  access: Access;
  role: string | null;
  memberships: Membership[];
  name: string | null;
  profile: Profile | null;
  booster: MyContext["booster"];
  seller: MyContext["seller"];
};

const nameOf = (role: string | null, memberships: Membership[], hostId: string, email: string) => {
  const mine = memberships.find((m) => m.team_id === hostId);
  return mine?.display_name || memberships[0]?.display_name || (role ? email.split("@")[0] || null : null);
};

/** Loads everything in one call (30_my_context.sql). Before 30 is run it falls back to the five calls it replaces. */
export async function loadMe(uid: string, email: string, hostId: string): Promise<Me> {
  try {
    const c = await myContext();
    if (c?.signed_in) {
      const role = c.team_role || c.memberships.find((m) => m.team_id === hostId)?.role || null;
      return {
        isPlatform: !!c.platform,
        access: (c.access ?? {}) as Access,
        role,
        memberships: c.memberships,
        name: nameOf(role, c.memberships, hostId, email),
        profile: (c.profile as Profile | null) ?? null,
        booster: c.booster ?? null,
        seller: c.seller ?? null,
      };
    }
  } catch {
    /* 30_my_context.sql not run yet: use the older calls below */
  }
  const db = supabase();
  const [plat, access, role, memberships, profile] = await Promise.all([
    isPlatformAdmin().catch(() => false),
    myAccess<Access>().catch(() => ({}) as Access),
    teamRole(hostId).catch(() => null),
    reads.myMemberships(db, uid).catch(() => [] as Membership[]),
    reads.getProfile(db, uid).catch(() => null),
  ]);
  const myRole = role || memberships.find((m) => m.team_id === hostId)?.role || null;
  return {
    isPlatform: !!plat,
    access: access ?? {},
    role: myRole,
    memberships,
    name: nameOf(myRole, memberships, hostId, email),
    profile: profile as Profile | null,
    booster: null,
    seller: null,
  };
}

let client: QueryClient | null = null;
/** AuthBootstrap hands over the app's query client, so the store and the pages share one cache. */
export const setMeClient = (qc: QueryClient | null) => {
  client = qc;
};
/** Fetches the answer through the shared cache (always fresh), or directly when there is no query client (tests). */
export const fetchMe = (uid: string, email: string, hostId: string): Promise<Me> =>
  client
    ? client.fetchQuery({ queryKey: meKey(uid), queryFn: () => loadMe(uid, email, hostId), staleTime: 0 })
    : loadMe(uid, email, hostId);
/** Signing out: drop everything loaded for the person. Only the storefront stays (public rows, keyed per person). */
export function clearPrivate() {
  client?.removeQueries({ predicate: (q) => !(q.queryKey[0] === "store" && q.queryKey[1] == null) });
  forgetChat();
}
/** Marks the answer stale (the MeSync query in AuthBootstrap then refetches it). */
export const invalidateMe = () => client?.invalidateQueries({ queryKey: ["me"] });
