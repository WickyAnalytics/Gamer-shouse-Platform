"use client";
import { useMemo } from "react";
import { useStore } from "@/features/catalog/use-store";
import { rowsOf } from "@/features/catalog/lib/catalog";
import type { Run } from "@/features/runs/lib/runs";
import { cartLines } from "./lib/cart";
import { useCart, usePicks } from "./store";

/** Items and preview total across every game's cart (header cart button). */
export function useCartInfo() {
  const store = useStore().data;
  const cart = useCart((s) => s.cart);
  const picks = usePicks((s) => s.picks);
  return useMemo(() => {
    let count = 0;
    let total = 0;
    if (!store) return { count, total };
    const st = { items: store.catalog.items, runs: store.runs as unknown as Run[] };
    for (const g of rowsOf(st, "game")) {
      const c = cart[g.data.slug];
      if (!c || !Object.keys(c).length) continue;
      for (const l of cartLines(st, g, c, picks)) {
        count += l.qty;
        total += (l.p ?? 0) * l.qty;
      }
    }
    return { count, total };
  }, [store, cart, picks]);
}
