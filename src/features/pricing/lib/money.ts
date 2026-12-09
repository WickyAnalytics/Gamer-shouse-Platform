/** Whole dollars as "$24", anything else with two decimals "$24.50" (legacy render.money). */
export const money = (n: number | string | null | undefined): string => {
  const v = Number(n);
  return "$" + (Number.isInteger(v) ? v : v.toFixed(2));
};

/** A plain price like "25", "$25" or "25.5"; anything else ("Quote", "from 20", "") is null (legacy render.num). */
export const num = (p: unknown): number | null => {
  const s = String(p ?? "").trim();
  const n = parseFloat(s.replace(/[^\d.]/g, ""));
  return /\d/.test(s) && /^\$?\s*\d+(\.\d+)?$/.test(s) && Number.isFinite(n) ? n : null;
};

// ── display currency: prices are always charged in USD; other currencies are shown for guidance only ──
// Site settings → Currencies, one per line: CODE | rate per 1 USD | symbol   (e.g. EUR | 0.92 | €)
export type Currency = { code: string; rate: number; sym: string };
export const USD: Currency = { code: "USD", rate: 1, sym: "$" };

export const currencies = (site: { currencies?: string[] } | null | undefined): Currency[] => [
  USD,
  ...(site?.currencies ?? [])
    .map((l) => {
      const [c, r, y] = String(l)
        .split("|")
        .map((x) => x.trim());
      return {
        code: (c || "").toUpperCase().slice(0, 5),
        rate: parseFloat(r ?? ""),
        sym: y || (c || "").toUpperCase() + " ",
      };
    })
    .filter((x) => /^[A-Z]{3,5}$/.test(x.code) && x.code !== "USD" && x.rate > 0),
];

/** A USD amount shown in the visitor's display currency (legacy pmoney with the global CUR). */
export const pmoney = (n: number | string, cur: Currency = USD): string =>
  cur.code === "USD" ? money(n) : cur.sym + (Math.round(+n * cur.rate * 100) / 100).toFixed(2).replace(/\.00$/, "");
