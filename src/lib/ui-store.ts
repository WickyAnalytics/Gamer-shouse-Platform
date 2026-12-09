"use client";
import { create } from "zustand";

// Global open/closed state of the shared overlays (old <dialog> elements in index.html).
type Ui = {
  login: null | { mode: "in" | "up"; resolve?: (v: unknown) => void };
  cartOpen: boolean;
  sheetOpen: boolean;
  openLogin: (mode?: "in" | "up") => Promise<unknown>;
  closeLogin: (v?: unknown) => void;
  setCart: (open: boolean) => void;
  setSheet: (open: boolean) => void;
  /** checkout dialog for one game's cart (legacy openOrder); step 1 = details, 2 = payment */
  checkout: null | { game: string; step: 1 | 2 };
  openCheckout: (game: string, step?: 1 | 2) => void;
  closeCheckout: () => void;
  /** discount code applied in checkout; also previewed on the service page (the database checks it again) */
  disc: null | { code: string; percent: number };
  setDisc: (d: Ui["disc"]) => void;
};
export const useUi = create<Ui>((set, get) => ({
  login: null,
  cartOpen: false,
  sheetOpen: false,
  openLogin: (mode = "in") => new Promise((resolve) => set({ login: { mode, resolve } })),
  closeLogin: (v = null) => {
    get().login?.resolve?.(v);
    set({ login: null });
  },
  setCart: (cartOpen) => set({ cartOpen }),
  setSheet: (sheetOpen) => set({ sheetOpen }),
  checkout: null,
  openCheckout: (game, step = 1) => set({ checkout: { game, step }, cartOpen: false }),
  closeCheckout: () => set({ checkout: null }),
  disc: null,
  setDisc: (disc) => set({ disc }),
}));
