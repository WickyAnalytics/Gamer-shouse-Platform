"use client";
import { create } from "zustand";
import type { Session, User } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase/client";
import { backendEnabled } from "@/lib/env";
import * as reads from "@/lib/supabase/table-reads";
import { isPlatformAdmin, myAccess, teamRole } from "@/lib/supabase/rpc/auth";
import type { Access, Membership, Profile } from "./types";

// Session + role state (legacy data.js session/loadRole/team). One store for the whole site.
type AuthState = {
  ready: boolean;
  session: Session | null;
  team: reads.SiteTeam | null;
  teamMissing: boolean;
  role: string | null; // role in the site's team: owner | admin | booster …
  name: string | null;
  memberships: Membership[];
  isPlatform: boolean;
  access: Access;
  profile: Profile | null;
  setSession: (s: Session | null) => void;
  loadTeam: () => Promise<reads.SiteTeam | null>;
  loadRole: () => Promise<string | null>;
  reset: () => void;
};

export const useAuth = create<AuthState>((set, get) => ({
  ready: false,
  session: null,
  team: null,
  teamMissing: false,
  role: null,
  name: null,
  memberships: [],
  isPlatform: false,
  access: {},
  profile: null,
  setSession: (session) => set({ session }),
  loadTeam: async () => {
    if (!backendEnabled) return null;
    const team = await reads.loadTeam(supabase());
    set({ team, teamMissing: !team });
    return team;
  },
  loadRole: async () => {
    const { session, team } = get();
    set({ role: null, name: null, memberships: [], isPlatform: false, access: {}, profile: null });
    if (!session || !team) return null;
    const db = supabase();
    const uid = session.user.id;
    const [plat, access, role, memberships, profile] = await Promise.all([
      isPlatformAdmin().catch(() => false),
      myAccess<Access>().catch(() => ({}) as Access), // 10_roles.sql not run yet = v7 behaviour
      teamRole(team.id).catch((e) => {
        console.warn("team_role failed (run supabase/03_marketplace.sql)", e);
        return null;
      }),
      reads.myMemberships(db, uid).catch(() => [] as Membership[]),
      reads.getProfile(db, uid).catch(() => null),
    ]);
    const mine = memberships.find((m) => m.team_id === team.id);
    const myRole = role || mine?.role || null;
    const name =
      mine?.display_name ||
      memberships[0]?.display_name ||
      (myRole ? (session.user.email || "").split("@")[0] || null : null);
    set({
      isPlatform: !!plat,
      access: access ?? {},
      role: myRole,
      memberships,
      name,
      profile: profile as Profile | null,
    });
    return myRole;
  },
  reset: () => set({ role: null, name: null, memberships: [], isPlatform: false, access: {}, profile: null }),
}));

// ── derived checks (UI only; the database checks everything again) ──
export const userOf = (s: AuthState): User | null => s.session?.user ?? null;
export const can = (s: Pick<AuthState, "access">, perm: string) => !!(s.access.active_perms ?? []).includes(perm);
export const needsMfa = (s: Pick<AuthState, "access">) =>
  !!(s.access.needs_mfa && s.access.mfa_required && !s.access.mfa_ok);
export const isStaffAnywhere = (s: Pick<AuthState, "role" | "memberships" | "access">) =>
  !!(s.role || s.memberships.length || s.access.can_view_orders);
export const useCan = (perm: string) => useAuth((s) => can(s, perm));
