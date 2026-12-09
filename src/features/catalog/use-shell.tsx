"use client";
import { createContext, useContext, useMemo } from "react";
import { useStore } from "./use-store";
import { useCtx } from "@/features/auth/use-ctx";
import { shellOf, type ShellData } from "./shell";

export const ShellContext = createContext<ShellData | null>(null);

/** Header/footer data: the live store once it has loaded (includes hidden rows for staff), else the build-time slice. */
export function useShell(): ShellData {
  const built = useContext(ShellContext);
  const live = useStore().data;
  const { admin } = useCtx();
  return useMemo(() => (live ? shellOf(live.catalog, live.teams, admin) : (built as ShellData)), [live, built, admin]);
}

export function ShellProvider({ value, children }: { value: ShellData; children: React.ReactNode }) {
  return <ShellContext.Provider value={value}>{children}</ShellContext.Provider>;
}
