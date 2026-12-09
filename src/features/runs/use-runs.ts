"use client";
import { useEffect } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { backendEnabled } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";
import { loadRuns } from "@/lib/supabase/table-reads";
import { STORE_KEY, type Store } from "@/features/catalog/use-store";

const byStart = (a: { starts_at?: string | null }, b: { starts_at?: string | null }) =>
  (a.starts_at ? Date.parse(a.starts_at) : Infinity) - (b.starts_at ? Date.parse(b.starts_at) : Infinity);

/** Reload just the runs (after booking seats) — legacy refreshRuns. */
export function useRefreshRuns() {
  const qc = useQueryClient();
  return async () => {
    if (!backendEnabled) return;
    const runs = await loadRuns(supabase());
    qc.setQueriesData<Store>({ queryKey: STORE_KEY }, (s) => (s ? { ...s, runs } : s));
  };
}

/** One live connection while a runs list is on screen: seats and status update by themselves (Supabase Realtime),
 *  with a 30-second refresh as a fallback when the connection can't be made (legacy product.liveRuns). */
export function useLiveRuns(on: boolean) {
  const qc = useQueryClient();
  const refresh = useRefreshRuns();
  useEffect(() => {
    if (!on || !backendEnabled) return;
    let poll: ReturnType<typeof setInterval> | undefined;
    const startPoll = () => (poll ??= setInterval(() => !document.hidden && void refresh().catch(() => {}), 30_000));
    const ch = supabase()
      .channel("runs-live")
      .on("postgres_changes", { event: "*", schema: "public", table: "runs" }, (p) => {
        qc.setQueriesData<Store>({ queryKey: STORE_KEY }, (s) => {
          if (!s) return s;
          if (p.eventType === "DELETE") return { ...s, runs: s.runs.filter((x) => x.id !== (p.old as { id?: string }).id) };
          const rec = p.new as Store["runs"][number];
          const i = s.runs.findIndex((x) => x.id === rec.id);
          const runs = i >= 0 ? s.runs.map((x, k) => (k === i ? { ...x, ...rec } : x)) : [...s.runs, rec];
          return { ...s, runs: runs.sort(byStart) };
        });
      })
      .subscribe((status) => {
        if (status === "SUBSCRIBED") {
          clearInterval(poll);
          poll = undefined;
        } else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT" || status === "CLOSED") startPoll();
      });
    return () => {
      clearInterval(poll);
      void supabase().removeChannel(ch);
    };
  }, [on, qc, refresh]);
}
