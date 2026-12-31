"use client";
import { useShallow } from "zustand/react/shallow";
import { canBuy, type Me } from "@/lib/access";
import { useAuth } from "./store";

const meOf = (a: ReturnType<typeof useAuth.getState>): Me => ({
  signed: !!a.session,
  isPlatform: a.isPlatform,
  role: a.access.role,
  owner: a.access.owner,
  activePerms: a.access.active_perms ?? NONE,
  memberships: a.memberships,
});
const NONE: readonly string[] = [];

/** The signed-in person, in the shape src/lib/access.ts works with. */
export const useMe = (): Me => useAuth(useShallow(meOf));
export const useCanBuy = () => useAuth((a) => canBuy(meOf(a)));
/** For handlers outside React (the chat widget's "add to cart"). */
export const canBuyNow = () => canBuy(meOf(useAuth.getState()));
