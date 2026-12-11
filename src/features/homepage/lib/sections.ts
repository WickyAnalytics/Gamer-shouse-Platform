// Homepage sections the admin can hide and reorder (Arrange homepage). Saved in site.data.home_sections as a list
// like ["hero", "!runs", …]; "!" = hidden. Sections added in later versions are appended; keys never change.
// Redesign Stage 3 (2026-12-11): the home page got simpler. The sections in MOVED now show on another page (the
// Boosting page or the All games page) in the same order, and the switch in Arrange homepage still hides them there.
export const HOME_SECTIONS = [
  ["promo", "Promo bar with codes and countdown"],
  ["hero", "Hero with game picker"],
  ["popular", "Popular games (Boosting page)"],
  ["hot", "Top services (Boosting page)"],
  ["runs", "Upcoming runs schedule (Boosting page)"],
  ["games", "All games grid (All games page)"],
  ["values", "Why us cards"],
  ["stats", "Numbers strip (Boosting page)"],
  ["ticker", "Games ticker (All games page)"],
  ["how", "How it works"],
  ["protection", "House Guarantee"],
  ["reviews", "Reviews wall"],
  ["rewards", "VIP ladder, rewards (Boosting page)"],
  ["teams", "Teams and boosters (hidden from clients: see Members)"],
  ["faq", "FAQ"],
  ["contact", "Talk to us + custom request (Boosting page)"],
  ["recruit", "Booster recruitment (Boosting page)"],
  ["help", "Help strip: chat, Discord, track order"],
] as const;
export type HomeSection = (typeof HOME_SECTIONS)[number][0];

/** Where a section lives since the simpler home page (Stage 3; owner feedback 11 Dec 2026: why-us and the House
 *  Guarantee back on home, teams and boosters never shown to clients). Anything not listed shows on the home page. */
export const MOVED: Partial<Record<HomeSection, "boosting" | "games" | "none">> = {
  popular: "boosting",
  hot: "boosting",
  runs: "boosting",
  stats: "boosting",
  rewards: "boosting",
  teams: "none",
  contact: "boosting",
  recruit: "boosting",
  games: "games",
  ticker: "games",
};
/** Sections for one page, in the admin's order, with their on/off switch. */
export const sectionsFor = (s: { home_sections?: unknown } | null | undefined, page: "home" | "boosting" | "games") =>
  homeOrder(s).filter(({ k }) => (MOVED[k] ?? "home") === page);
const OFF_BY_DEFAULT = new Set<string>(["runs"]);

export function homeOrder(s: { home_sections?: unknown } | null | undefined): Array<{ k: HomeSection; on: boolean }> {
  const saved = Array.isArray(s?.home_sections) ? s.home_sections.map(String) : [];
  const known = new Set<string>(HOME_SECTIONS.map((x) => x[0]));
  const out: Array<{ k: HomeSection; on: boolean }> = [];
  for (const x of saved) {
    const k = x.replace(/^!/, "");
    if (known.has(k) && !out.some((o) => o.k === k)) out.push({ k: k as HomeSection, on: !x.startsWith("!") });
  }
  for (const [k] of HOME_SECTIONS) if (!out.some((o) => o.k === k)) out.push({ k, on: !OFF_BY_DEFAULT.has(k) });
  return out;
}
