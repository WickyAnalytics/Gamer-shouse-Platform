// The tracking link of an order (legacy render.trackLink). Pure apart from the page address.
import { routes } from "@/lib/routes";
import { withBase } from "@/lib/url";

/** Full address of the tracking page for an order code (was …/#/track/CODE). With the key it is the guest's private link. */
export const trackLink = (code: string, origin = typeof location === "undefined" ? "" : location.origin, key?: string) =>
  origin + withBase(routes.track(code, undefined, key));
