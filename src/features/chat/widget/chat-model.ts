"use client";
import { create } from "zustand";
import {
  chatClose,
  chatConfig,
  chatHandoff,
  chatLeave,
  chatOrderKey,
  chatPost,
  chatStart,
  chatThread,
} from "@/lib/supabase/rpc/chat";
import { supportStream } from "@/lib/supabase/edge";
import type { Json } from "@/types/database";
import { formPass } from "@/features/spam/turnstile";
import { keyFor, newOrderKey, saveKey } from "@/lib/order-keys";
import { CHAT_KEY, useChatUi } from "./state";

// The support chat's state and its talks with the database (legacy chat.js, same rules and timings).
// Everything the client sees comes from chat_thread(), which never returns internal notes.

export type Card = {
  type: "service" | "run" | "order" | "cart";
  added?: boolean;
  [k: string]: unknown;
};
export type Msg = {
  id?: number;
  /** key for messages shown before the database gave them an id */
  lk?: number;
  role: "client" | "ai" | "admin" | "system";
  body: string;
  name?: string | null;
  at?: string;
  local?: boolean;
  localAi?: boolean;
  meta?: { cards?: Card[]; choices?: Array<{ n: string | number; label: string }>; bot?: boolean; kind?: string };
};
export type ChatCfg = {
  agent_name?: string;
  welcome?: string;
  ai?: boolean;
  bot?: string;
  reply_time?: string;
  avatar?: string;
  captcha?: boolean;
};
type ThreadReply = {
  status: Status;
  assigned_name: string | null;
  order: string | null;
  reply_time: string;
  offer_leave: boolean;
  left_message: boolean;
  rating: number | null;
  messages: Msg[];
};
export type Status = "ai" | "waiting" | "assigned" | "resolved";
export type PageCtx = { game?: string; page?: string; order?: string; cart?: unknown[] };
export type Host = {
  page: () => PageCtx;
  addToCart: (line: unknown, discount?: unknown) => boolean;
  openCart: () => void;
  signedIn: () => boolean;
  email: () => string;
};

type S = {
  thread: string | null;
  token: string | null;
  msgs: Msg[];
  last: number;
  status: Status;
  assigned: string | null;
  order: string | null;
  replyTime: string;
  offerLeave: boolean;
  left: boolean;
  rating: number | null;
  rate: boolean;
  thanks: boolean;
  busy: boolean;
  live: null | { lk: number; status: string };
  err: string;
  cfg: ChatCfg | null;
  wantHuman: boolean;
  /** bumps when the whole panel should be drawn again (legacy paint(): form reset, focus) */
  paintN: number;
};
const saved = (): Pick<S, "thread" | "token"> => {
  try {
    const s = JSON.parse(localStorage.getItem(CHAT_KEY) || "null") as { thread?: string; token?: string } | null;
    if (s?.thread) return { thread: s.thread, token: s.token || null };
  } catch {}
  return { thread: null, token: null };
};
export const useChat = create<S>(() => ({
  ...saved(),
  msgs: [],
  last: 0,
  status: "ai",
  assigned: null,
  order: null,
  replyTime: "",
  offerLeave: false,
  left: false,
  rating: null,
  rate: false,
  thanks: false,
  busy: false,
  live: null,
  err: "",
  cfg: null,
  wantHuman: false,
  paintN: 0,
}));
const get = useChat.getState;
const set = useChat.setState;
const repaint = () => set((s) => ({ paintN: s.paintN + 1 }));
let lk = 0;
let host: Host = {
  page: () => ({}),
  addToCart: () => false,
  openCart: () => {},
  signedIn: () => false,
  email: () => "",
};
export const setHost = (h: Host) => {
  host = h;
};
export const getHost = () => host;
const page = (): PageCtx => {
  try {
    return host.page() || {};
  } catch {
    return {};
  }
};
const pageJson = () => page() as unknown as Json;

function saveIds() {
  const { thread, token } = get();
  try {
    if (thread) localStorage.setItem(CHAT_KEY, JSON.stringify({ thread, token }));
    else localStorage.removeItem(CHAT_KEY);
  } catch {}
}

function merge(list: Msg[] | null | undefined) {
  const msgs = [...get().msgs];
  let unread = 0;
  const open = useChatUi.getState().open;
  for (const m of list || []) {
    if (msgs.some((x) => x.id === m.id)) continue;
    // the streamed answer is already on screen: give it its id instead of showing it twice
    const i =
      m.role === "ai" ? msgs.findIndex((x) => x.localAi && !x.id && x.body.trim() === String(m.body).trim()) : -1;
    if (i >= 0) {
      msgs[i] = { ...msgs[i]!, id: m.id };
      continue;
    }
    msgs.push(m);
    if (!open && m.role !== "client") unread++;
  }
  msgs.sort((a, b) => (a.id ?? 1e15) - (b.id ?? 1e15));
  const last = Math.max(get().last, ...msgs.filter((m) => m.id).map((m) => m.id!), 0);
  set({ msgs, last });
  if (unread) useChatUi.getState().setUnread(useChatUi.getState().unread + unread);
}

export async function loadCfg() {
  if (get().cfg) return;
  try {
    set({ cfg: await chatConfig<ChatCfg>() });
  } catch {
    set({ cfg: { agent_name: "Support", welcome: "Hi! How can we help?", ai: false, reply_time: "" } });
  }
}

export async function poll() {
  const s = get();
  if (!s.thread || s.live) return;
  try {
    const r = await chatThread<ThreadReply>(s.thread, s.token, s.last);
    if (get().thread !== s.thread) return; // signed out, or another chat was opened meanwhile
    set({
      status: r.status,
      assigned: r.assigned_name,
      order: r.order,
      replyTime: r.reply_time,
      offerLeave: !!r.offer_leave,
      left: !!r.left_message,
      rating: r.rating,
      err: "",
    });
    merge(r.messages);
    const n = get();
    if (n.status === "resolved" && n.rating == null && !n.thanks) set({ rate: true });
  } catch (e) {
    if (/not found/i.test((e as Error).message)) {
      set({ thread: null, token: null, msgs: [], last: 0 });
      saveIds();
    }
  }
}

/** 47: before a guest opens an order that staff made in this chat, get its private key and save it in this browser. */
export async function openOrderKey(code: string) {
  const { thread, token } = get();
  if (host.signedIn() || !thread || keyFor(code)) return;
  const key = newOrderKey();
  if (await chatOrderKey(thread, token, code, key).catch(() => false)) saveKey(code, key);
}

// signing out (state.ts forgetChat): nothing of this chat stays on the screen or in memory
if (typeof window !== "undefined")
  window.addEventListener("gh:signed-out", () => {
    clearInterval(timer);
    set({ thread: null, token: null, msgs: [], last: 0, status: "ai", assigned: null, order: null, left: false, rate: false, thanks: false, err: "" });
    repaint();
  });

let timer: ReturnType<typeof setInterval> | undefined;
export function schedule() {
  clearInterval(timer);
  const s = get();
  if (!s.thread) return;
  // open: every 3 s (replies from the team arrive here); closed: every 30 s while a human may still answer
  if (useChatUi.getState().open) timer = setInterval(() => !document.hidden && void poll(), 3000);
  else if (s.status !== "resolved") timer = setInterval(() => !document.hidden && void poll(), 30000);
}
export const stopSchedule = () => clearInterval(timer);

export async function attach(thread: string, token: string | null) {
  set({ thread, token, msgs: [], last: 0, thanks: false, rate: false, status: "waiting" });
  saveIds();
  useChatUi.getState().openPanel();
}

async function start(form: HTMLFormElement | null) {
  const f = form ? (Object.fromEntries(new FormData(form)) as Record<string, string>) : {};
  const pass = !host.signedIn() && get().cfg?.captcha && form ? await formPass(form, "chat") : null;
  const r = await chatStart<{ thread: string; token: string; resumed?: boolean }>(
    pass as string, // null when no check is needed, like the old site
    f.name || "",
    f.email || "",
    f.order || page().order || "",
    pageJson(),
  );
  set({ thread: r.thread, token: r.token, msgs: [], last: 0, thanks: false, rate: false });
  saveIds();
  if (r.resumed) await poll();
}

/** Puts the text back in the box when sending failed. */
let restoreText: (t: string) => void = () => {};
export const onRestoreText = (fn: (t: string) => void) => {
  restoreText = fn;
};

export async function send(raw: string) {
  const text = String(raw || "").trim();
  if (!text || get().busy) return;
  const mine: Msg = { role: "client", body: text, local: true, lk: ++lk };
  set((s) => ({ busy: true, err: "", msgs: [...s.msgs, mine] }));
  try {
    const s = get();
    const r = await chatPost<{ id: number; ai?: boolean; ticket?: string }>(s.thread!, s.token, text, pageJson());
    set((x) => ({
      msgs: x.msgs.map((m) => (m.lk === mine.lk ? { ...m, id: r.id, local: false } : m)),
      last: Math.max(x.last, r.id),
      thanks: false,
      rate: false,
      status: x.status === "resolved" ? "ai" : x.status,
    }));
    if (r.ai && r.ticket) await stream(r.ticket);
    else await poll();
  } catch (e) {
    set((x) => ({
      err: (e as Error).message || "Could not send. Please try again.",
      msgs: x.msgs.filter((m) => m.lk !== mine.lk),
    }));
    restoreText(text);
  } finally {
    set({ busy: false });
  }
}

let abort: AbortController | null = null;
async function stream(ticket: string) {
  const key = ++lk;
  const ai: Msg = { role: "ai", name: get().cfg?.agent_name, body: "", localAi: true, lk: key, meta: { cards: [] } };
  set((s) => ({ live: { lk: key, status: "Thinking…" }, msgs: [...s.msgs, ai] }));
  const upd = (fn: (m: Msg) => Msg) => set((s) => ({ msgs: s.msgs.map((m) => (m.lk === key ? fn(m) : m)) }));
  abort = new AbortController();
  try {
    await supportStream(
      get().thread!,
      ticket,
      (ev) => {
        const d = ev.d as string | number | undefined;
        if (ev.t === "delta") {
          upd((m) => ({ ...m, body: m.body + String(d ?? "") }));
          set((s) => ({ live: s.live && { ...s.live, status: "" } }));
        } else if (ev.t === "reset")
          upd((m) => ({ ...m, body: m.body.slice(0, Math.max(0, m.body.length - (+(d ?? 0) || 0))) }));
        else if (ev.t === "status") set((s) => ({ live: s.live && { ...s.live, status: String(d ?? "") } }));
        else if (ev.t === "card") {
          const c = ev.card as (Card & { line?: unknown }) | undefined;
          if (c?.type === "cart") {
            const card = { ...c, added: !!host.addToCart(c.line) };
            upd((m) => ({ ...m, meta: { ...m.meta, cards: [...(m.meta?.cards ?? []), card] } }));
          }
        } else if (ev.t === "handoff") set({ status: "waiting" });
        else if (ev.t === "done") {
          if (ev.id) upd((m) => ({ ...m, id: ev.id as number }));
          if (ev.status) set({ status: ev.status as Status });
        }
      },
      abort.signal,
    );
  } catch {
    set((s) => ({
      msgs: s.msgs.filter((m) => m.lk !== key || !!m.body),
      err: "The assistant could not answer. Tap “Talk to a human” and our team will reply.",
    }));
  }
  set({ live: null });
  abort = null;
  await poll();
}

// ── actions from the panel ──
export async function human(focusName: () => void) {
  try {
    if (!get().thread) {
      if (!host.signedIn()) {
        focusName();
        set({
          err: "Write your name, e-mail and message, then tap Start chat: we will pass you to a human.",
          wantHuman: true,
        });
        return;
      }
      await start(null);
    }
    const s = get();
    await chatHandoff(s.thread!, s.token);
    set({ status: "waiting" });
    await poll();
    repaint();
  } catch (er) {
    set({ err: (er as Error).message });
  }
}
export function endChat() {
  set({ rate: true });
}
export async function skipRate() {
  const s = get();
  try {
    await chatClose(s.thread!, s.token, null);
  } catch {}
  set({ rate: false, thanks: true, status: "resolved" });
  repaint();
}
export function newChat() {
  if (!host.signedIn()) {
    set({ thread: null, token: null });
    saveIds();
  }
  set({ msgs: [], last: 0, thanks: false, status: "ai", order: null });
  repaint();
}
export async function submitText(form: HTMLFormElement, text: string, clear: () => void) {
  if (!text.trim()) return;
  try {
    if (!get().thread) {
      form.querySelector("[type=submit]")?.setAttribute("disabled", "");
      await start(form.id === "cp-start" ? form : null);
      repaint();
    } else clear();
    await send(text);
    if (get().wantHuman) {
      set({ wantHuman: false });
      const s = get();
      await chatHandoff(s.thread!, s.token).catch(() => {});
      await poll();
      repaint();
    }
    schedule();
  } catch (er) {
    set({ err: (er as Error).message });
    repaint();
  }
}
export async function leave(via: string, contact: string, body: string) {
  const s = get();
  try {
    await chatLeave(s.thread!, s.token, via, contact, body);
    set({ left: true });
    await poll();
  } catch (er) {
    set({ err: (er as Error).message });
  }
}
export async function rate(rating: number | null, note: string) {
  const s = get();
  try {
    await chatClose(s.thread!, s.token, rating, note);
    set({ rate: false, thanks: true, status: "resolved" });
    repaint();
    schedule();
  } catch (er) {
    set({ err: (er as Error).message });
  }
}
export function markCardAdded(lkOrId: number, byId: boolean, ci: number) {
  set((s) => ({
    msgs: s.msgs.map((m) =>
      (byId ? m.id === lkOrId : m.lk === lkOrId) && m.meta?.cards
        ? { ...m, meta: { ...m.meta, cards: m.meta.cards.map((c, i) => (i === ci ? { ...c, added: true } : c)) } }
        : m,
    ),
  }));
}
export const subline = (s: Pick<S, "status" | "assigned" | "replyTime" | "cfg">) =>
  s.status === "waiting"
    ? `An admin has been notified · usual reply time: ${s.replyTime || s.cfg?.reply_time || "soon"}`
    : s.status === "assigned"
      ? `Chatting with ${s.assigned || "our team"}`
      : s.status === "resolved"
        ? "Chat ended"
        : s.cfg?.ai
          ? "AI assistant · answers right away"
          : s.cfg?.bot === "menu"
            ? "Assistant · instant answers, or a human"
            : "Our team replies here";
