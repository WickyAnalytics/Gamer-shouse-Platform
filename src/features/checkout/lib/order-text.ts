// The plain-text order summary sent to Discord with a new order, and the tracking link (legacy render.orderText /
// trackLink). Pure apart from the page address. Prices here are the preview; the database total is the real one.
import { money } from "@/features/pricing/lib/money";
import { cartSum, totalText, type CartLine } from "@/features/cart/lib/cart";
import type { GameRow } from "@/features/catalog/types";
import { routes } from "@/lib/routes";
import { withBase } from "@/lib/url";

export type OrderForm = { name: string; discord: string; character?: string; discount?: string; plan?: string; message?: string };

/** Full address of the tracking page for an order code (was …/#/track/CODE). With the key it is the guest's private
 *  link; the text for Discord never carries the key. */
export const trackLink = (code: string, origin = typeof location === "undefined" ? "" : location.origin, key?: string) =>
  origin + withBase(routes.track(code, undefined, key));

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
    "Payment: I will pay before the work starts",
    f.message ? `Notes: ${f.message}` : "",
    `Track: ${trackLink(code, origin)}`,
  ]
    .filter((x, i, a) => x !== "" || a[i - 1] !== "")
    .join("\n");
}
