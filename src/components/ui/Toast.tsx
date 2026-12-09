"use client";
import { create } from "zustand";
import { cn } from "@/lib/cn";

type ToastItem = { id: number; msg: string; bad: boolean };
type ToastState = { items: ToastItem[]; push: (msg: string, bad?: boolean) => void; drop: (id: number) => void };

let next = 0;
export const useToasts = create<ToastState>((set, get) => ({
  items: [],
  push: (msg, bad = false) => {
    const id = ++next;
    set({ items: [...get().items, { id, msg, bad }] });
    setTimeout(() => get().drop(id), bad ? 6000 : 2800); // same timings as the old toast()
  },
  drop: (id) => set({ items: get().items.filter((t) => t.id !== id) }),
}));

/** toast("Saved") / toast("Something failed", true), callable from anywhere (legacy ui.js). */
export const toast = (msg: string, bad = false) => useToasts.getState().push(msg, bad);

export function Toaster() {
  const items = useToasts((s) => s.items);
  return (
    <div aria-live="polite" className="pointer-events-none fixed end-5 bottom-21 z-[100] flex flex-col-reverse gap-3">
      {items.map((t) => (
        <div
          key={t.id}
          role="status"
          className={cn(
            "toast max-w-85 rounded-[10px] border bg-[#1d1236] px-4.5 py-3",
            t.bad ? "bad border-danger" : "border-ok",
          )}
        >
          {t.msg}
        </div>
      ))}
    </div>
  );
}
