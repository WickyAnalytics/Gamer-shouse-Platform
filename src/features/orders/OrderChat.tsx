"use client";
import { orderKeys, POLL, pollEvery } from "./api";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { orderChat, postOrderMessage } from "@/lib/supabase/rpc/orders";
import { jobChat, jobChatPost } from "@/lib/supabase/rpc/jobs";
import { supabase } from "@/lib/supabase/client";
import { loadMessages } from "@/lib/supabase/table-reads";
import { postStaffMessage } from "@/features/admin/admin-writes";
import { formPass } from "@/features/spam/turnstile";
import { fmt, type ChatMsg } from "./types";

/** Client and team talk inside the order (legacy orders.chatHtml + app.loadChat/sendChat). Polls every 8 s while the
 *  page is visible. The first message from a visitor carries an anti-spam pass. job = the booster's own job (47): through
 *  job_chat, first name of the client only. */
export function OrderChat({
  code = "",
  staff,
  job,
}: {
  code?: string;
  staff?: { id: string; team_id: string };
  job?: string;
}) {
  const me = staff || job ? "team" : "client";
  const key = staff?.id ?? job ?? code;
  const qc = useQueryClient();
  const box = useRef<HTMLDivElement>(null);
  const log = useRef<HTMLDivElement>(null);
  const input = useRef<HTMLInputElement>(null);
  const [sending, setSending] = useState(false);
  const q = useQuery({
    queryKey: orderKeys.chat(key),
    queryFn: () =>
      staff
        ? (loadMessages(supabase(), staff.id) as Promise<ChatMsg[]>)
        : job
          ? jobChat(job).then((r) => r.messages)
          : orderChat<ChatMsg>(code),
    refetchInterval: pollEvery(POLL.live),
    retry: false,
  });
  const msgs = q.data ?? [];
  useEffect(() => {
    if (log.current) log.current.scrollTop = log.current.scrollHeight;
  }, [msgs.length]);
  const send = async () => {
    const inp = input.current!,
      body = inp.value.trim();
    if (!body) return;
    setSending(true);
    try {
      if (staff) await postStaffMessage(staff, body);
      else if (job) await jobChatPost(job, body);
      else {
        const first = !msgs.some((m) => m.sender === "client");
        await postOrderMessage(code, body, first ? await formPass(box.current!, "chat") : null);
      }
      inp.value = "";
      await qc.invalidateQueries({ queryKey: ["order-chat", key] });
    } catch (err) {
      toast((err as Error).message, true);
    }
    setSending(false);
    requestAnimationFrame(() => input.current?.focus());
  };
  return (
    <div className="chat" {...(staff ? { "data-staff-chat": staff.id } : job ? { "data-job-chat": job } : { "data-chat": code })} ref={box}>
      {q.isPending ? (
        <p className="muted">Loading chat…</p>
      ) : q.isError ? (
        <p className="muted">The chat could not load. Try again in a moment.</p>
      ) : (
        <>
          <h4>Chat</h4>
          <div className="chat-log" role="log" aria-live="polite" ref={log}>
            {msgs.length ? (
              msgs.map((m, i) => (
                <p key={i} className={`msg ${m.sender === me ? "me" : "them"}`}>
                  <b>
                    {m.sender === "team"
                      ? m.name || m.sender_name || "Team"
                      : m.sender === "seller"
                        ? `${m.name || m.sender_name || "Seller"} · Seller`
                        : m.name || m.sender_name || "Client"}
                  </b>
                  <span>{m.body}</span>
                  <time>{fmt(m.at || m.created_at)}</time>
                </p>
              ))
            ) : (
              <p className="muted">No messages yet. Ask your question here.</p>
            )}
          </div>
          <div className="chat-form">
            <input
              ref={input}
              name="body"
              maxLength={1000}
              placeholder="Write a message"
              aria-label="Message"
              autoComplete="off"
              disabled={sending}
              onKeyDown={(e) => {
                if (e.key === "Enter") {
                  e.preventDefault();
                  void send();
                }
              }}
            />
            <button className={btn("primary sm")} type="button" data-chat-send onClick={() => void send()}>
              Send
            </button>
          </div>
        </>
      )}
    </div>
  );
}
