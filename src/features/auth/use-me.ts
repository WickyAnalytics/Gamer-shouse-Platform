"use client";
import { useShallow } from "zustand/react/shallow";
import { canBuy, homeFor, safeNext, type Me } from "@/lib/access";
import { lastWorkspace } from "@/lib/workspace";
import { useAuth } from "./store";

const NONE: readonly string[] = [];
const meOf = (a: ReturnType<typeof useAuth.getState>): Me => ({
  signed: !!a.session,
  isPlatform: a.isPlatform,
  role: a.access.role,
  owner: a.access.owner,
  activePerms: a.access.active_perms ?? NONE,
  storedPerms: a.access.perms ?? NONE,
  memberships: a.memberships,
  suspended: !!a.access.suspended,
  mfaPending: !!(a.access.needs_mfa && a.access.mfa_required && !a.access.mfa_ok),
  seller: a.seller?.status ?? null,
});

/** The signed-in person, in the shape src/lib/access.ts works with. */
export const useMe = (): Me => useAuth(useShallow(meOf));
export const useCanBuy = () => useAuth((a) => canBuy(meOf(a)));
/** For handlers outside React (the chat widget's "add to cart"). */
export const canBuyNow = () => canBuy(meOf(useAuth.getState()));

/** loading: the session or the answer to "who am I" is on its way. failed: that answer could not be loaded. */
export const useMeState = () =>
  useAuth((a) => {
    if (!a.ready) return "loading" as const;
    if (!a.session || a.meFor === a.session.user.id) return "ready" as const;
    return a.meFailed ? ("failed" as const) : ("loading" as const);
  });

/** Where the sign-in page sends the person: the page they wanted, their last workspace, or their first page. */
export function landing(next?: string | null): string {
  const a = useAuth.getState(),
    me = meOf(a);
  return safeNext(next, me) ?? homeFor(me, lastWorkspace(a.session?.user.id));
}
/** ?next= of the address bar (read in handlers and effects only). */
export const nextParam = () => new URLSearchParams(window.location.search).get("next");
