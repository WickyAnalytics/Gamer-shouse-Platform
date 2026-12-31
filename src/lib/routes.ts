// Typed links for every page, and the map from the old "#/" addresses to the new ones.
// Paths here never include the GitHub Pages folder: next/link and the router add it (basePath).
const enc = encodeURIComponent;
export const routes = {
  home: () => "/",
  section: (id: string) => `/#${id}`,
  /** The three hubs: every game, Player 1 (boosting) and Player 2 (marketplace). */
  games: () => "/games/",
  boosting: (id?: string) => (id ? `/boosting/#${id}` : "/boosting/"),
  marketplace: () => "/marketplace/",
  /** Sellers: apply, list offers, deliver sales (22_seller_market.sql). */
  sell: () => "/sell/",
  game: (slug: string) => `/game/${enc(slug)}/`,
  service: (id: string) => `/service/${enc(id)}/`,
  runs: () => "/runs/",
  checkout: (game?: string) => (game ? `/checkout/?game=${enc(game)}` : "/checkout/"),
  /** key: a guest order's private key, after # so it never reaches a server or a log (lib/order-keys.ts). */
  track: (code?: string, pay?: string, key?: string) =>
    code ? `/track/?code=${enc(code)}${pay ? `&pay=${enc(pay)}` : ""}${key ? `#k=${enc(key)}` : ""}` : "/track/",
  /** A booster's custom service link (43_ranks_and_custom_links.sql). */
  offer: (token?: string) => (token ? `/offer/?t=${enc(token)}` : "/offer/"),
  account: () => "/account/",
  /** next: the page to open after signing in (checked by access.ts safeNext). */
  login: (next?: string) => (next ? `/login/?next=${enc(next)}` : "/login/"),
  signup: () => "/signup/",
  reset: () => "/reset/",
  twoFactor: (next?: string) => (next ? `/two-factor/?next=${enc(next)}` : "/two-factor/"),
  apply: () => "/apply/",
  myProfile: () => "/me/profile/",
  verify: () => "/me/verify/",
  team: (slug: string) => `/team/${enc(slug)}/`,
  booster: (slug: string) => `/booster/${enc(slug)}/`,
  page: (slug: string) => `/page/${enc(slug)}/`,
  pages: () => "/pages/",
  design: () => "/design/",
  roles: (tab?: string) => (tab ? `/roles/?tab=${enc(tab)}` : "/roles/"),
  support: (tab?: string, thread?: string) =>
    `/support/${tab || thread ? "?" : ""}${tab ? `tab=${enc(tab)}` : ""}${tab && thread ? "&" : ""}${thread ? `thread=${enc(thread)}` : ""}`,
  trust: (tab = "reviews") => `/trust/${enc(tab)}/`,
  dashboard: () => "/dashboard/",
  /** Boosters: job board, applications and their own jobs (27_job_board.sql). */
  jobs: () => "/jobs/",
  hub: () => "/hub/",
  admin: () => "/admin/",
  catalogImport: () => "/admin/catalog/import/",
  bulkEdit: (game?: string) => (game ? `/admin/catalog/bulk/?game=${enc(game)}` : "/admin/catalog/bulk/"),
  arrangeHome: () => "/admin/homepage/",
  spam: () => "/admin/spam/",
} as const;

/**
 * Old hash address → new path (legacy app.js route()). Returns null when the hash is not an old route
 * (e.g. "#faq" anchors). "#admin" → the sign-in page.
 */
export function hashToPath(hash: string): string | null {
  const h = hash.startsWith("#") ? hash : `#${hash}`;
  if (h === "#admin") return routes.login();
  if (!h.startsWith("#/")) return null;
  const [pathPart = "", query = ""] = h.slice(1).split("?");
  const qs = query ? `?${query}` : "";
  const add = (p: string) => (qs ? (p.includes("?") ? `${p}&${query}` : `${p}${qs}`) : p);
  let m: RegExpMatchArray | null;
  const p = pathPart;
  if ((m = p.match(/^\/game\/([a-z0-9-]+)/))) return add(routes.game(m[1]!));
  if ((m = p.match(/^\/service\/([A-Za-z0-9-]+)/))) return add(routes.service(m[1]!));
  if ((m = p.match(/^\/track(?:\/([A-Za-z0-9-]+))?(?:\/(paid|pending|cancelled|failed))?/)))
    return add(routes.track((m[1] || "").toUpperCase() || undefined, m[2]));
  if ((m = p.match(/^\/team\/([a-z0-9-]+)/))) return add(routes.team(m[1]!));
  if ((m = p.match(/^\/booster\/([a-z0-9-]+)/))) return add(routes.booster(m[1]!));
  if (p.startsWith("/me/profile")) return add(routes.myProfile());
  if ((m = p.match(/^\/trust(?:\/([a-z]+))?/))) return add(routes.trust(m[1] || "reviews"));
  if ((m = p.match(/^\/page\/([a-z0-9-]+)/))) return add(routes.page(m[1]!));
  if (p.startsWith("/pages")) return add(routes.pages());
  if (p.startsWith("/dashboard")) return add(routes.dashboard());
  if (p.startsWith("/jobs")) return add(routes.jobs());
  if (p.startsWith("/hub")) return add(routes.hub());
  if (p.startsWith("/admin")) return add(routes.admin());
  if (p.startsWith("/account")) return add(routes.account());
  if (p.startsWith("/design")) return add(routes.design());
  if (p.startsWith("/games")) return add(routes.games());
  if (p.startsWith("/boosting")) return add(routes.boosting());
  if (p.startsWith("/marketplace") || p.startsWith("/market")) return add(routes.marketplace());
  if (p.startsWith("/roles/security")) return add(routes.twoFactor());
  if ((m = p.match(/^\/roles(?:\/([a-z]+))?/))) return add(routes.roles(m[1]));
  if ((m = p.match(/^\/support(?:\/([a-z]+))?(?:\/([0-9a-f-]{36}))?/))) return add(routes.support(m[1], m[2]));
  return add(routes.home());
}
