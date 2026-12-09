/** Escape the five HTML characters (legacy render.esc). Only needed where we build an HTML string ourselves
 *  (mdLite for SafeHtml); everything else is React, which escapes text on its own. */
export const esc = (s: unknown): string =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c] as string,
  );
