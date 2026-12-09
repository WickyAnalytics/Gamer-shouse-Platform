"use client";
import { create } from "zustand";
import { persist } from "zustand/middleware";
import { plainJsonStorage } from "@/lib/storage";

// Cart and option picks, kept in this browser under the old keys:
//   gh_cart  = { [gameSlug]: { [serviceId | "run:<runId>"]: qty } }
//   gh_picks = { [serviceId]: picks }   (choice index, "from-to", or ticked indexes per option group)
export type Cart = Record<string, Record<string, number>>;
export type PicksMap = Record<string, unknown[]>;

type CartState = {
  cart: Cart;
  setQty: (game: string, id: string, qty: number) => void;
  add: (game: string, id: string, n?: number) => void;
  clearGame: (game: string) => void;
  prune: (game: string, keep: (id: string) => boolean) => void;
};
export const useCart = create<CartState>()(
  persist(
    (set, get) => ({
      cart: {},
      setQty: (game, id, qty) => {
        const g = { ...(get().cart[game] ?? {}) };
        if (qty > 0) g[id] = qty;
        else delete g[id];
        set({ cart: { ...get().cart, [game]: g } });
      },
      add: (game, id, n = 1) => get().setQty(game, id, (get().cart[game]?.[id] ?? 0) + n),
      clearGame: (game) => set({ cart: { ...get().cart, [game]: {} } }),
      prune: (game, keep) => {
        const g = get().cart[game];
        if (!g) return;
        const next = Object.fromEntries(Object.entries(g).filter(([id]) => keep(id)));
        if (Object.keys(next).length !== Object.keys(g).length) set({ cart: { ...get().cart, [game]: next } });
      },
    }),
    {
      name: "gh_cart",
      storage: plainJsonStorage<CartState>("cart", {}),
      partialize: (s) => ({ cart: s.cart }) as CartState,
      skipHydration: true,
    },
  ),
);

type PicksState = {
  picks: PicksMap;
  setPick: (serviceId: string, group: number, value: unknown) => void;
  setPicks: (serviceId: string, p: unknown[]) => void;
};
export const usePicks = create<PicksState>()(
  persist(
    (set, get) => ({
      picks: {},
      setPick: (id, group, value) => {
        const p = [...(get().picks[id] ?? [])];
        p[group] = value;
        set({ picks: { ...get().picks, [id]: p } });
      },
      setPicks: (id, p) => set({ picks: { ...get().picks, [id]: p } }),
    }),
    {
      name: "gh_picks",
      storage: plainJsonStorage<PicksState>("picks", {}),
      partialize: (s) => ({ picks: s.picks }) as PicksState,
      skipHydration: true,
    },
  ),
);
