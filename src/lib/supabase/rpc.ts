import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";
import { keyForArgs } from "@/lib/order-keys";

export type Fns = Database["public"]["Functions"];
export type FnName = keyof Fns;
export type Args<F extends FnName> = Fns[F]["Args"];
export type Returns<F extends FnName> = Fns[F]["Returns"];

type ClientGetter = () => SupabaseClient<Database>;
let getClient: ClientGetter | null = null;
/** Registered once by the browser providers (and by tests). Keeps this module free of "use client". */
export const setRpcClient = (g: ClientGetter) => {
  getClient = g;
};

/** Every database call from the site goes through here: argument names and types are checked against the SQL.
 *  A call about a guest order this browser has the key of carries it (47); orderKey = the key of a new order. */
export async function call<F extends FnName, R = Returns<F>>(fn: F, args?: Args<F>, orderKey?: string): Promise<R> {
  if (!getClient) throw new Error("The store isn’t connected to its database yet.");
  const q = getClient().rpc(fn, (args ?? {}) as never);
  const key = orderKey ?? keyForArgs(args as Record<string, unknown> | undefined);
  const { data, error } = await (key ? q.setHeader("x-order-key", key) : q);
  if (error) throw new Error(error.message || error.details || "Request failed");
  return data as R;
}
