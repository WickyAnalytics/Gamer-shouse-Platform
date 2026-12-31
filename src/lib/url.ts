// Links and pictures come from admins and clients, so every URL passes through safeUrl before it reaches the page.
// Allowed: http(s), mailto, base64 images, and relative paths. Anything else with a scheme (javascript:, data:text…) → "".
export const safeUrl = (input: unknown): string => {
  const u = String(input ?? "").trim();
  if (!u) return "";
  if (/^(https?:|mailto:|data:image\/(png|jpe?g|webp|gif|svg\+xml);base64,)/i.test(u)) return u;
  if (/^[a-z][a-z0-9+.-]*:/i.test(u)) return "";
  try {
    return encodeURI(decodeURI(u));
  } catch {
    return "";
  }
};

// pictures, GIFs and short videos (mp4 / webm) all work wherever a picture is allowed
export const isVideo = (u: unknown): boolean => /\.(mp4|webm|m4v|ogv)(\?|#|$)/i.test(String(u ?? ""));

/** Prefix a site-internal path with the GitHub Pages folder (for plain <a>/<img>, not next/link). */
export const withBase = (path: string): string => `${process.env.NEXT_PUBLIC_BASE_PATH ?? ""}${path}`;

/** The other way round: a browser pathname without the GitHub Pages folder. */
export const withoutBase = (path: string): string => {
  const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
  return base && (path === base || path.startsWith(`${base}/`)) ? path.slice(base.length) || "/" : path;
};

/** A picture address from Site settings: safeUrl, and old relative paths ("assets/img/logo.webp") resolved from
 *  the site root, since pages now live in folders (/game/aion-2/) and the site sits in the GitHub Pages folder. */
export const mediaUrl = (input: unknown): string => {
  const u = safeUrl(input);
  if (!u || /^([a-z][a-z0-9+.-]*:|\/\/|#)/i.test(u)) return u;
  return withBase(u.startsWith("/") ? u : `/${u.replace(/^\.\//, "")}`);
};
