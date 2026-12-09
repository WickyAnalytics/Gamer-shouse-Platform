import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";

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

/** Every database call from the site goes through here: argument names and types are checked against the SQL. */
export async function call<F extends FnName, R = Returns<F>>(fn: F, args?: Args<F>): Promise<R> {
  if (!getClient) throw new Error("The store isn’t connected to its database yet.");
  const { data, error } = await getClient().rpc(fn, (args ?? {}) as never);
  if (error) throw new Error(error.message || error.details || "Request failed");
  return data as R;
}
