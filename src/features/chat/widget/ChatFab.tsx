"use client";
import dynamic from "next/dynamic";
import { useEffect } from "react";
import { backendEnabled } from "@/lib/env";
import { CHAT_KEY, useChatUi } from "./state";

const ChatPanel = dynamic(() => import("./ChatPanel").then((m) => m.ChatPanel), { ssr: false });

/** The floating "Chat with us" button (legacy #chat-fab + app.chatLoad). The panel code loads on the first press,
 *  or quietly after load when this browser already has a conversation, to show replies that came in. */
export function ChatFab() {
  const loaded = useChatUi((s) => s.loaded);
  const open = useChatUi((s) => s.open);
  const unread = useChatUi((s) => s.unread);
  useEffect(() => {
    if (!backendEnabled) return;
    const ui = useChatUi.getState();
    let idle: ReturnType<typeof setTimeout> | undefined;
    try {
      if (localStorage.getItem(CHAT_KEY)) idle = setTimeout(ui.load, 2500);
    } catch {}
    const onAttach = (e: Event) => {
      const d = (e as CustomEvent<{ thread: string; token: string | null }>).detail;
      if (d?.thread) useChatUi.getState().requestAttach(d.thread, d.token);
    };
    // any link or button marked data-open-chat (e.g. in page text) opens the chat; "human" asks for a person
    const onClick = (e: MouseEvent) => {
      const h = (e.target as Element | null)?.closest?.<HTMLElement>("[data-open-chat]");
      if (!h) return;
      e.preventDefault();
      useChatUi.getState().openPanel(h.dataset.openChat === "human");
    };
    window.addEventListener("gh:chat-attach", onAttach);
    document.addEventListener("click", onClick);
    return () => {
      clearTimeout(idle);
      window.removeEventListener("gh:chat-attach", onAttach);
      document.removeEventListener("click", onClick);
    };
  }, []);
  useEffect(() => {
    document.body.classList.toggle("chat-open", open);
  }, [open]);
  const n = open ? 0 : unread;
  return (
    <>
      <button
        id="chat-fab"
        className="chat-fab"
        type="button"
        aria-controls="chat-panel"
        aria-expanded={open}
        hidden={!backendEnabled}
        onClick={() => {
          const s = useChatUi.getState();
          if (s.open) s.setOpen(false);
          else s.openPanel();
        }}
      >
        <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true">
          <path
            fill="currentColor"
            d="M4 4h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-5 4v-4H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z"
          />
        </svg>
        <span>Chat with us</span>
        {n ? (
          <span className="chat-dot" aria-label={`${n} new`}>
            {n > 9 ? "9+" : n}
          </span>
        ) : null}
      </button>
      {loaded ? <ChatPanel /> : null}
    </>
  );
}
