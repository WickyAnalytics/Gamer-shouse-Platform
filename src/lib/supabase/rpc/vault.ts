import { call } from "../rpc";
import type { Json } from "@/types/database";

// Login vault (13_runs_checkout.sql). Secrets live in Supabase Vault. view_order_login works only for the assigned
// booster while the order is in progress, logs every view and is rate limited. Never cache or store the result.
export type VaultLogin = { login: string; password: string; extra?: string | null };
export const setOrderLogin = (code: string, login: string, password: string, extra?: string | null) =>
  call("set_order_login", { p_code: code, p_login: login, p_password: password, p_extra: extra || null });
export const deleteOrderLogin = (code: string) => call("delete_order_login", { p_code: code });
export const orderLoginState = <T = Json>(code: string) => call<"order_login_state", T>("order_login_state", { p_code: code });
export const orderLoginStatus = <T = Json>(orderId: string) => call<"order_login_status", T>("order_login_status", { p_order: orderId });
export const viewOrderLogin = (orderId: string) => call<"view_order_login", VaultLogin>("view_order_login", { p_order: orderId });
