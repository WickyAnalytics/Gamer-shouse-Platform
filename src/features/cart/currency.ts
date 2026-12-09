"use client";
import { create } from "zustand";
import { readRaw, writeRaw } from "@/lib/storage";
import { currencies, USD, type Currency } from "@/features/pricing/lib/money";

// Display currency (guidance only; orders are always charged in USD). Stored as the plain code under "gh_cur".
type CurState = { code: string; hydrate: () => void; set: (code: string) => void };
export const useCurrencyCode = create<CurState>((set) => ({
  code: "USD",
  hydrate: () => set({ code: readRaw("gh_cur") || "USD" }),
  set: (code) => {
    writeRaw("gh_cur", code);
    set({ code });
  },
}));
/** The visitor's currency among the ones the admin listed (falls back to USD). */
export const useCurrency = (site: { currencies?: string[] } | null | undefined): Currency => {
  const code = useCurrencyCode((s) => s.code);
  return currencies(site).find((c) => c.code === code) ?? currencies(site)[0] ?? USD;
};
