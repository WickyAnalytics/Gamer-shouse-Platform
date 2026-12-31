"use client";
import { create } from "zustand";

// The light part of the support chat: always on the page, never imports Supabase. The panel itself
// (ChatPanel.tsx) is loaded on demand, like the old lazy chat.js.
export const CHAT_KEY = "gh_chat";
type ChatUi = {
  /** the panel module has been asked for (it stays loaded and keeps polling from then on) */
  loaded: boolean;
  open: boolean;
  focusHuman: boolean;
  unread: number;
  /** text to put in the message box when the panel opens ("Ask for a price" on a service) */
  draft: string | null;
  /** a thread the server just created for this browser (problem report on an order) */
  attach: null | { thread: string; token: string | null };
  load: () => void;
  openPanel: (focusHuman?: boolean, draft?: string | null) => void;
  takeDraft: () => string | null;
  setOpen: (open: boolean) => void;
  setUnread: (n: number) => void;
  requestAttach: (thread: string, token: string | null) => void;
  takeAttach: () => ChatUi["attach"];
};
export const useChatUi = create<ChatUi>((set, get) => ({
  loaded: false,
  open: false,
  focusHuman: false,
  unread: 0,
  draft: null,
  attach: null,
  load: () => set({ loaded: true }),
  openPanel: (focusHuman = false, draft = null) => set({ loaded: true, open: true, focusHuman, unread: 0, draft }),
  takeDraft: () => {
    const d = get().draft;
    if (d) set({ draft: null });
    return d;
  },
  setOpen: (open) => set(open ? { open, unread: 0 } : { open, focusHuman: false }),
  setUnread: (unread) => set({ unread }),
  requestAttach: (thread, token) => set({ loaded: true, attach: { thread, token } }),
  takeAttach: () => {
    const a = get().attach;
    if (a) set({ attach: null });
    return a;
  },
}));

/** Signing out: the next person on this device must not find this chat. The loaded panel listens (chat-model.ts). */
export function forgetChat() {
  try {
    localStorage.removeItem(CHAT_KEY);
  } catch {}
  useChatUi.setState({ open: false, unread: 0, draft: null, attach: null });
  if (typeof window !== "undefined") window.dispatchEvent(new Event("gh:signed-out"));
}

/** "Ask for a price": services without a fixed price can't be ordered directly (21_no_zero_orders.sql). This opens the
 *  support chat with the service named in the message box, so staff can quote it and create the order. */
export function askForPrice(title: string, game?: string | null, opts?: string | null) {
  const what = [title, game ? `(${game})` : "", opts ? `: ${opts}` : ""].filter(Boolean).join(" ");
  useChatUi.getState().openPanel(false, `Hi! Could you give me a price for ${what}?`);
}
