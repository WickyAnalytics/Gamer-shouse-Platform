// Homepage sections the admin can hide and reorder (Arrange homepage). Saved in site.data.home_sections as a list
// like ["hero", "!runs", …]; "!" = hidden. Sections added in later versions are appended.
export const HOME_SECTIONS = [
  ["promo", "Promo bar with codes and countdown"],
  ["hero", "Hero with game picker"],
  ["popular", "Popular games carousel"],
  ["hot", "Hot services"],
  ["runs", "Upcoming runs schedule"],
  ["games", "All games grid"],
  ["values", "Why us cards"],
  ["stats", "Numbers strip"],
  ["ticker", "Games ticker"],
  ["how", "How it works"],
  ["protection", "Buyer protection"],
  ["reviews", "Reviews wall"],
  ["rewards", "VIP ladder (rewards)"],
  ["teams", "Teams and boosters"],
  ["faq", "FAQ"],
  ["contact", "Talk to us + custom request"],
  ["recruit", "Booster recruitment"],
] as const;
export type HomeSection = (typeof HOME_SECTIONS)[number][0];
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
