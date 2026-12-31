"use client";
import { queryOptions, useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/components/ui/Toast";
import { supabase } from "@/lib/supabase/client";
import { loadOrders } from "@/lib/supabase/table-reads";
import { orderTick } from "@/lib/supabase/rpc/orders";
import { POLL, pollEvery } from "@/lib/poll";
import type { Order } from "./dashboard/lib";

// Phase 5 (A5): ONE place for the order screens' query keys, the polling policy and the "run an action, then refresh"
// pattern that every screen used to copy. Keys are built here and nowhere else, so an action refreshes exactly the
// lists that can have changed.

export { POLL, pollEvery } from "@/lib/poll";

export const orderKeys = {
  all: ["orders"] as const,
  /** every order the signed-in person can read (the dashboard, the nav badge and Members share it) */
  list: (uid: string) => ["orders", uid] as const,
  closeout: (uid: string) => ["closeout", uid] as const,
  /** stage + buttons the database sends for the listed orders (26_order_stage.sql) */
  actions: (uid: string) => ["order-actions", uid] as const,
  members: (uid: string) => ["members", uid] as const,
  /** the list of a team leader (48) */
  team: (uid: string) => ["team-orders", uid] as const,
  /** the buyer's track page */
  track: (code: string) => ["track", code] as const,
  mine: (uid: string) => ["my-orders", uid] as const,
  chat: (key: string) => ["order-chat", key] as const,
};

export const jobKeys = {
  board: (uid: string) => ["job-board", uid] as const,
  applications: (uid: string) => ["job-apps", uid] as const,
  mine: (uid: string) => ["my-jobs", uid] as const,
  history: (orderId: string) => ["job-history", orderId] as const,
  applicants: (orderId: string) => ["applicants", orderId] as const,
};

/** The order list. Confirms the orders whose protection period ended first (29_confirm_and_payout_gate.sql), so the list
 *  and the buttons agree. Same options everywhere = one shared cache entry. */
export const ordersQuery = (uid: string, enabled = true) =>
  queryOptions({
    queryKey: orderKeys.list(uid),
    queryFn: () => orderTick().then(() => loadOrders(supabase()) as Promise<Order[]>),
    refetchInterval: pollEvery(POLL.slow),
    enabled,
  });

/** Refetch everything an order change can touch. The actions list goes last: it is computed for the fresh order list. */
export function useOrderRefresh(uid: string) {
  const qc = useQueryClient();
  return async () => {
    try {
      await Promise.all([
        qc.refetchQueries({ queryKey: orderKeys.list(uid) }),
        qc.refetchQueries({ queryKey: orderKeys.members(uid) }),
        qc.refetchQueries({ queryKey: orderKeys.closeout(uid) }),
      ]);
      await qc.refetchQueries({ queryKey: orderKeys.actions(uid) });
    } catch (e) {
      toast((e as Error).message, true);
    }
  };
}

/** Runs one order action: a failure becomes a red toast (never an unhandled error), a success refreshes the order lists
 *  and shows `ok`. `fn` may return false to say "the person cancelled" (nothing runs, nothing is shown). */
export function useOrderAction(uid: string) {
  const refresh = useOrderRefresh(uid);
  const m = useMutation({
    mutationFn: async (a: { fn: () => Promise<unknown> | false; ok?: string }) => {
      const r = a.fn();
      if (!r) return false;
      await r;
      return true;
    },
    onSuccess: async (did, a) => {
      if (!did) return;
      await refresh();
      if (a.ok) toast(a.ok);
    },
    onError: (e) => toast((e as Error).message || String(e), true),
  });
  return (fn: () => Promise<unknown> | false, ok?: string) =>
    m.mutateAsync({ fn, ok }).then(
      () => undefined,
      () => undefined,
    );
}

/** Runs `fn`; a failure becomes a red toast instead of an unhandled error. */
export const guard = async (fn: () => Promise<unknown>) => {
  try {
    await fn();
  } catch (e) {
    toast((e as Error).message || String(e), true);
  }
};
