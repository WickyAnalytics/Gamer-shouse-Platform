// The plain-text order summary sent to Discord with a new order, and the tracking link (legacy render.orderText /
// trackLink). Pure apart from the page address. Prices here are the preview; the database total is the real one.
import { money } from "@/features/pricing/lib/money";
import { cartSum, totalText, type CartLine } from "@/features/cart/lib/cart";
import type { GameRow } from "@/features/catalog/types";
import { routes } from "@/lib/routes";
import { withBase } from "@/lib/url";

export type OrderForm = { name: string; discord: string; character?: string; discount?: string; plan?: string; message?: string };

/** Full address of the tracking page for an order code (was …/#/track/CODE). */
export const trackLink = (code: string, origin = typeof location === "undefined" ? "" : location.origin) => origin + withBase(routes.track(code));

export function orderText(g: Pick<GameRow, "data">, lines: CartLine[], f: OrderForm, code: string, teamName = "", origin?: string): string {
  const sum = cartSum(lines);
  return [
    `New ${g.data.name} order ${code}`,
    "",
    ...lines.map((l) => `- ${l.r.data.title}${l.optText ? " (" + l.optText + ")" : ""} x${l.qty}: ${l.p !== null ? money(+(l.p * l.qty).toFixed(2)) : "quote needed"}`),
    "",
    `Estimated total: ${totalText(sum)}`,
    f.discount ? `Discount code: ${f.discount}` : "",
    `Name: ${f.name}`,
    `Discord: ${f.discord}`,
    f.character ? `Server / character: ${f.character}` : "",
    `Team: ${teamName || "no preference (the owner picks)"}`,
    `Payment: ${f.plan === "upfront" ? "I will pay before you start" : "I will pay when the work is done"}`,
    f.message ? `Notes: ${f.message}` : "",
    `Track: ${trackLink(code, origin)}`,
  ]
    .filter((x, i, a) => x !== "" || a[i - 1] !== "")
    .join("\n");
}
