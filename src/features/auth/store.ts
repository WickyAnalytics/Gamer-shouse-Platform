"use client";
import { create } from "zustand";
import type { Session, User } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase/client";
import { backendEnabled } from "@/lib/env";
import * as reads from "@/lib/supabase/table-reads";
import { fetchMe, type Me } from "./me";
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
  /** 30_my_context.sql: the booster workload and the seller status (null before 30 is run, or for other people) */
  booster: Me["booster"];
  seller: Me["seller"];
  setSession: (s: Session | null) => void;
  loadTeam: () => Promise<reads.SiteTeam | null>;
  /** Loads the "who am I" answer (one call, cached under ["me", uid]) and puts it in the store. */
  loadRole: () => Promise<string | null>;
  /** Puts an answer in the store (used by loadRole and by the background refresh in AuthBootstrap). */
  applyMe: (m: Me) => void;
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
  booster: null,
  seller: null,
  setSession: (session) => set({ session }),
  loadTeam: async () => {
    if (!backendEnabled) return null;
    const team = await reads.loadTeam(supabase());
    set({ team, teamMissing: !team });
    return team;
  },
  loadRole: async () => {
    const { session, team } = get();
    if (!session || !team) {
      get().reset();
      return null;
    }
    const m = await fetchMe(session.user.id, session.user.email || "", team.id);
    // another person signed in while this was loading: ignore the late answer
    if (get().session?.user.id !== session.user.id) return null;
    get().applyMe(m);
    return m.role;
  },
  applyMe: (m) =>
    set({
      isPlatform: m.isPlatform,
      access: m.access,
      role: m.role,
      memberships: m.memberships,
      name: m.name,
      profile: m.profile,
      booster: m.booster,
      seller: m.seller,
    }),
  reset: () =>
    set({
      role: null,
      name: null,
      memberships: [],
      isPlatform: false,
      access: {},
      profile: null,
      booster: null,
      seller: null,
    }),
}));

// ── derived checks (UI only; the database checks everything again) ──
export const userOf = (s: AuthState): User | null => s.session?.user ?? null;
export const can = (s: Pick<AuthState, "access">, perm: string) => !!(s.access.active_perms ?? []).includes(perm);
export const needsMfa = (s: Pick<AuthState, "access">) =>
  !!(s.access.needs_mfa && s.access.mfa_required && !s.access.mfa_ok);
/** Orders desk and Team hub: people who may read orders and team leaders. A plain booster works in /jobs/ (47). */
export const isStaffAnywhere = (s: Pick<AuthState, "role" | "memberships" | "access" | "isPlatform">) =>
  !!(
    s.isPlatform ||
    s.access.can_view_orders ||
    (s.role && s.role !== "booster") ||
    s.memberships.some((m) => m.role !== "booster")
  );
export const useCan = (perm: string) => useAuth((s) => can(s, perm));
