import { call } from "../rpc";
import type { Json } from "@/types/database";

// 17_payments.sql. An order turns Paid only when the provider confirms the full amount (service role, in SQL).
export type PayConfig = { paypal?: boolean; crypto?: boolean; manual?: boolean; mode?: string; [k: string]: Json | undefined };
export type PaymentTicket = { payment: string; ticket: string };
export const paymentConfig = () => call<"payment_config", PayConfig | null>("payment_config");
export const orderPayments = <R = Json>(code: string) => call<"order_payments", R>("order_payments", { p_code: code });
export const paymentStart = (code: string, provider: "paypal" | "crypto") => call<"payment_start", PaymentTicket>("payment_start", { p_code: code, p_provider: provider });
export const paymentSettingsGet = <R = Json>() => call<"payment_settings_get", R>("payment_settings_get");
export const paymentSettingsSave = (p: Json) => call("payment_settings_save", { p });
export const paymentsAdmin = <R = Json>(status?: string | null, q?: string | null) =>
  call<"payments_admin", R>("payments_admin", { p_status: status || "all", p_q: q || "" });
