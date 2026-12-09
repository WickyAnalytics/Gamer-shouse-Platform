"use client";
import { create } from "zustand";
import { toast } from "@/components/ui/Toast";

/** Storefront editor actions (Site & icons, + Game, Teams, Discounts…). The staff bundle registers the real
 *  handlers when it loads, so the public pages don't carry the editor code (legacy app.js data-act handlers). */
export type AdminAction =
  | "edit-site"
  | "add-game"
  | "add"
  | "import-catalog"
  | "teams"
  | "discounts"
  | "team"
  | "home-sections"
  | "import-starter"
  | "edit-game"
  | "add-category"
  | "add-in-cat"
  | "import-prices"
  | "grid"
  | "hide-game"
  | "del-game"
  | "cat-up"
  | "cat-down"
  | "add-team"
  | "edit-team"
  | "team-settings"
  | "del-team"
  | "run-new"
  | "run-edit"
  | "edit-service"
  | "tr-feature"
  | "tr-reply"
  | "hide-booster";
export type ItemAct = "up" | "down" | "hide" | "edit" | "del";
type Handler = (arg?: unknown) => void | Promise<void>;
type Reg = {
  handlers: Partial<Record<AdminAction, Handler>>;
  item?: (act: ItemAct, row: { id: string }) => void | Promise<void>;
  register: (h: Partial<Record<AdminAction, Handler>>, item?: Reg["item"]) => void;
};
export const useAdminActions = create<Reg>((set) => ({
  handlers: {},
  register: (h, item) => set((s) => ({ handlers: { ...s.handlers, ...h }, item: item ?? s.item })),
}));
const notReady = () => toast("This editor is still loading. Try again in a moment.", true);
export async function runAdminAction(a: AdminAction, arg?: unknown) {
  const h = useAdminActions.getState().handlers[a];
  if (!h) return notReady();
  await h(arg);
}
export async function runItemAction(a: ItemAct, row: { id: string }) {
  const h = useAdminActions.getState().item;
  if (!h) return notReady();
  await h(a, row);
}
