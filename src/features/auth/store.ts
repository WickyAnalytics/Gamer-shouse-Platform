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
  /** the user id the role fields above belong to; null until the answer for the signed-in person is here */
  meFor: string | null;
  /** the answer could not be loaded (offline); the background refresh keeps trying */
  meFailed: boolean;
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
  meFor: null,
  meFailed: false,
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
      if (session) set({ meFailed: true }); // the site's team could not be loaded, so nobody can say who this is
      return null;
    }
    let m: Me;
    try {
      m = await fetchMe(session.user.id, session.user.email || "", team.id);
    } catch (e) {
      if (get().session?.user.id === session.user.id) set({ meFailed: true });
      throw e;
    }
    // another person signed in while this was loading: ignore the late answer
    if (get().session?.user.id !== session.user.id) return null;
    get().applyMe(m);
    return m.role;
  },
  applyMe: (m) =>
    set({
      meFor: get().session?.user.id ?? null,
      meFailed: false,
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
      meFor: null,
      meFailed: false,
    }),
}));

// ── derived checks (UI only; the database checks everything again) ──
export const userOf = (s: AuthState): User | null => s.session?.user ?? null;
export const can = (s: Pick<AuthState, "access">, perm: string) => !!(s.access.active_perms ?? []).includes(perm);
export const useCan = (perm: string) => useAuth((s) => can(s, perm));
