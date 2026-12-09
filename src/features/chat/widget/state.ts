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
  /** a thread the server just created for this browser (problem report on an order) */
  attach: null | { thread: string; token: string | null };
  load: () => void;
  openPanel: (focusHuman?: boolean) => void;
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
  attach: null,
  load: () => set({ loaded: true }),
  openPanel: (focusHuman = false) => set({ loaded: true, open: true, focusHuman, unread: 0 }),
  setOpen: (open) => set(open ? { open, unread: 0 } : { open, focusHuman: false }),
  setUnread: (unread) => set({ unread }),
  requestAttach: (thread, token) => set({ loaded: true, attach: { thread, token } }),
  takeAttach: () => {
    const a = get().attach;
    if (a) set({ attach: null });
    return a;
  },
}));
