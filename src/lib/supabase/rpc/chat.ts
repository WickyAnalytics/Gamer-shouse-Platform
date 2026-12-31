import { call } from "../rpc";
import type { Json } from "@/types/database";

// 14_support_chat.sql + 15_chat_menu_bot.sql. Guests prove ownership of a thread with the token chat_start returns.
// Everything a client sees comes from chat_thread(), which never returns internal notes.
type T = string | null | undefined;
export const chatConfig = <R = Json>() => call<"chat_config", R>("chat_config");
export const chatStart = <R = Json>(pass: string, name: T, email: T, orderCode: T, page?: Json) =>
  call<"chat_start", R>("chat_start", { p_captcha: pass, p_name: name || "", p_email: email || "", p_order_code: orderCode || null, p_page: page || {} });
export const chatThread = <R = Json>(thread: string, token: T, after = 0) =>
  call<"chat_thread", R>("chat_thread", { p_thread: thread, p_token: token || null, p_after: after });
export const chatPost = <R = Json>(thread: string, token: T, body: string, page?: Json) =>
  call<"chat_post", R>("chat_post", { p_thread: thread, p_token: token || null, p_body: body, p_page: page || {} });
/** 47: a guest whose order staff made in this chat gets a private key for it (once). false = not that order. */
export const chatOrderKey = (thread: string, token: T, code: string, key: string) =>
  call<"chat_order_key", boolean>("chat_order_key", { p_thread: thread, p_token: token || "", p_code: code }, key);
export const chatHandoff = <R = Json>(thread: string, token: T) => call<"chat_handoff", R>("chat_handoff", { p_thread: thread, p_token: token || null });
export const chatLeave = (thread: string, token: T, via: string, contact: string, body?: string | null) =>
  call("chat_leave_message", { p_thread: thread, p_token: token || null, p_via: via, p_contact: contact, p_body: body || "" });
export const chatClose = (thread: string, token: T, rating?: number | null, note?: string | null) =>
  call("chat_close", { p_thread: thread, p_token: token || null, p_rating: rating ?? null, p_note: note || null });
export const myChats = <R = Json>() => call<"my_chats", R>("my_chats");
// staff (permission "chat" / "ai_agent", checked in SQL)
export const chatInbox = <R = Json>(status = "open", q = "") => call<"chat_inbox", R>("chat_inbox", { p_status: status, p_q: q, p_limit: 150 });
export const chatOpen = <R = Json>(thread: string) => call<"chat_open", R>("chat_open", { p_thread: thread });
export const chatStaffPost = (thread: string, body: string, internal = false, meta: Json = {}) =>
  call("chat_staff_post", { p_thread: thread, p_body: body, p_internal: !!internal, p_meta: meta });
export const chatTakeOver = (thread: string) => call("chat_take_over", { p_thread: thread });
export const chatStaffList = <R = Json>() => call<"chat_staff_list", R>("chat_staff_list");
export const chatAssign = (thread: string, user: string | null) => call("chat_assign", { p_thread: thread, p_user: user });
export const chatSetStatus = (thread: string, status: string) => call("chat_set_status", { p_thread: thread, p_status: status });
export const chatCreateOrder = (thread: string, items: Json, notes?: string | null, discount?: string | null, discord?: string | null) =>
  call<"chat_create_order", string>("chat_create_order", { p_thread: thread, p_items: items ?? [], p_notes: notes || "", p_discount: discount || null, p_discord: discord || null });

/** Staff set the price of a service without a fixed price and create the order (21_no_zero_orders.sql). */
export const chatQuoteOrder = (thread: string, items: Json, price: number, notes?: string | null, discount?: string | null) =>
  call<"chat_quote_order", string>("chat_quote_order", { p_thread: thread, p_items: items, p_price: price, p_notes: notes || "", p_discount: discount || null, p_discord: null });
export const chatSetPrefs = (ping: boolean, sound: boolean) => call("chat_set_prefs", { p_discord_ping: !!ping, p_sound: !!sound });
export const chatExport = <R = Json>(thread?: string | null, from?: string | null, to?: string | null) =>
  call<"chat_export", R>("chat_export", { p_thread: thread || null, p_from: from || null, p_to: to || null });
export const chatDelete = (thread?: string | null, email?: string | null) => call("chat_delete", { p_thread: thread || null, p_email: email || null });
export const chatSettingsGet = <R = Json>() => call<"chat_settings_get", R>("chat_settings_get");
export const chatSettingsSave = (p: Json) => call("chat_settings_save", { p });
export const chatBotSave = (p: Json) => call("chat_bot_save", { p });
export const chatBotDefaults = <R = Json>() => call<"chat_bot_defaults", R>("chat_bot_defaults");
/** url null = keep the saved one, "" = remove. */
export const setSupportWebhook = (url: string | null, siteUrl?: string | null) =>
  call("set_support_webhook", { p_url: url ?? null, p_site_url: siteUrl ?? null });
export const chatUsageReport = <R = Json>() => call<"chat_usage_report", R>("chat_usage_report");
