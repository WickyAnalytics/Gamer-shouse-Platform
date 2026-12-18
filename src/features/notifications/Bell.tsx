"use client";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Icon } from "@/components/ui/Icon";
import { useAuth } from "@/features/auth/store";
import { myNotifications, notificationsRead, type MyNotifications } from "@/lib/supabase/rpc/notifications";
import { POLL, pollEvery } from "@/lib/poll";

export const notifKey = (uid: string | null | undefined) => ["notifications", uid ?? "none"] as const;

/** "5 min ago" style times, in the reader's language-neutral short form. */
export function ago(iso: string, now = Date.now()): string {
  const s = Math.max(0, Math.round((now - new Date(iso).getTime()) / 1000));
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} d ago`;
}

/** The notification bell (T-18). Polls with the shared policy (no Realtime) and refreshes when the tab gets focus. */
export function Bell() {
  const uid = useAuth((s) => s.session?.user.id ?? null);
  const qc = useQueryClient();
  const [open, setOpen] = useState(false);
  const btn = useRef<HTMLButtonElement>(null);
  const box = useRef<HTMLDivElement>(null);
  const q = useQuery({
    queryKey: notifKey(uid),
    queryFn: () => myNotifications(30),
    enabled: !!uid,
    staleTime: 10_000,
    refetchOnWindowFocus: true,
    refetchInterval: pollEvery(POLL.jobs),
    retry: false, // 31 not run yet: the bell simply stays quiet
  });
  const read = useMutation({
    mutationFn: (ids?: string[]) => notificationsRead(ids),
    onSuccess: () => qc.invalidateQueries({ queryKey: notifKey(uid) }),
  });

  useEffect(() => {
    if (!open) return;
    const inside = (t: EventTarget | null) => [btn, box].some((r) => r.current?.contains(t as Node));
    const onDown = (e: PointerEvent) => !inside(e.target) && setOpen(false);
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      btn.current?.focus();
      setOpen(false);
    };
    const onFocus = (e: FocusEvent) => !inside(e.target) && setOpen(false);
    document.addEventListener("pointerdown", onDown);
    document.addEventListener("keydown", onKey);
    document.addEventListener("focusin", onFocus);
    return () => {
      document.removeEventListener("pointerdown", onDown);
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("focusin", onFocus);
    };
  }, [open]);

  if (!uid || q.isError || !q.data) return null;
  const data: MyNotifications = q.data;
  const unread = data.unread;
  return (
    <div className="bell">
      <button
        ref={btn}
        type="button"
        className={unread ? "hdr-bell has" : "hdr-bell"}
        aria-label={unread ? `Notifications: ${unread} unread` : "Notifications"}
        aria-expanded={open}
        aria-controls="bell-panel"
        onClick={() => setOpen(!open)}
      >
        <Icon name="bell" size={22} />
        {unread > 0 && (
          <b className="cnt" aria-hidden="true">
            {unread > 99 ? "99+" : unread}
          </b>
        )}
      </button>
      <div ref={box} className="bell-panel" id="bell-panel" role="region" aria-label="Notifications" hidden={!open}>
        <div className="bell-head">
          <h2>Notifications</h2>
          <button
            type="button"
            className="bell-all"
            disabled={!unread || read.isPending}
            onClick={() => read.mutate(undefined)}
          >
            Mark all read
          </button>
        </div>
        {data.items.length === 0 ? (
          <p className="bell-empty">Nothing yet. We&rsquo;ll tell you here when something needs you.</p>
        ) : (
          <ul className="bell-list">
            {data.items.map((n) => {
              const inner = (
                <>
                  <b>{n.title}</b>
                  {n.body && <span>{n.body}</span>}
                  <time dateTime={n.created_at}>{ago(n.created_at)}</time>
                </>
              );
              const pick = () => {
                if (!n.read) read.mutate([n.id]);
                setOpen(false);
              };
              return (
                <li key={n.id} className={n.read ? "bell-item" : "bell-item new"}>
                  {n.link ? (
                    <Link href={n.link} onClick={pick}>
                      {!n.read && <span className="sr">Unread. </span>}
                      {inner}
                    </Link>
                  ) : (
                    <button type="button" onClick={pick}>
                      {!n.read && <span className="sr">Unread. </span>}
                      {inner}
                    </button>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </div>
    </div>
  );
}
