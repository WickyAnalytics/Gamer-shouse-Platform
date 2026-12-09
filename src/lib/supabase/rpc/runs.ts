import { call } from "../rpc";
import type { Json } from "@/types/database";

// 13_runs_checkout.sql: runs are written only through these; seats change only through orders.
export const saveRun = <T = Json>(p: Json, weeks = 1) => call<"save_run", T>("save_run", { p, p_weeks: weeks });
export const deleteRun = (id: string) => call("delete_run", { p_id: id });
