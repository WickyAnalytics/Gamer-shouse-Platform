// Service options and the live price preview. Mirrors public.opt_parse / opt_range / opt_price in SQL
// (09_option_parity.sql, 11_catalog.sql, 13_runs_checkout.sql): tests/unit/options-parity.test.ts checks both give the
// same answers. This is ONLY a preview; the database prices every order again (create_order).
//
// Choice group:  "Group: First | Choice +15 | Choice +20% | Choice x1.5"   (the first choice is the default)
// Add-on group:  "+Group: A +5 | B +10%"                                  (tick boxes, any number)
// Range group:   "Levels: range 1-60 step 1 @ 2 | 40-60 @ 3"  (from → to, priced per step; the first bracket
//                 "A-B @ RATE" with A ≤ step < B sets that step's price, otherwise the rate after "@", otherwise 0)
import { money, num } from "./money";

export type Choice = { label: string; kind: "add" | "pct" | "mult"; amt: number };
export type Range = {
  min: number;
  max: number;
  step: number;
  rate: number;
  brackets: Array<{ from: number; to: number; rate: number }>;
};
export type ChoiceGroup = { name: string; choices: Choice[]; addon?: false; range?: undefined };
export type AddonGroup = { name: string; choices: Choice[]; addon: true; range?: undefined };
export type RangeGroup = { name: string; range: Range; choices: []; addon?: undefined };
export type OptionGroup = ChoiceGroup | AddonGroup | RangeGroup;
/** Choice index (choice group), "from-to" (range group) or ticked indexes (add-on group). */
export type Pick = number | string | number[];
export type Picks = ReadonlyArray<unknown> | null | undefined;

const RANGE_RE = /^range\s+(\d+)\s*-\s*(\d+)(?:\s+step\s+(\d+))?(?:\s*@\s*\$?(\d+(?:\.\d+)?))?$/i;
const BRACKET_RE = /^(\d+)\s*-\s*(\d+)\s*@\s*\$?(\d+(?:\.\d+)?)$/;

export function parseRange(spec: string): Range | null {
  const parts = String(spec)
    .split("|")
    .map((x) => x.trim())
    .filter(Boolean);
  const m = (parts[0] || "").match(RANGE_RE);
  if (!m) return null;
  const min = +m[1]!,
    max = +m[2]!,
    step = m[3] ? +m[3] : 1,
    rate = m[4] ? +m[4] : 0;
  if (!(min < max) || step < 1 || (max - min) % step || (max - min) / step > 10000) return null;
  const brackets: Range["brackets"] = [];
  for (const b of parts.slice(1)) {
    const x = b.match(BRACKET_RE);
    if (!x || !(+x[1]! < +x[2]!)) return null;
    brackets.push({ from: +x[1]!, to: +x[2]!, rate: +x[3]! });
  }
  return { min, max, step, rate, brackets };
}

export function rangePick(rg: Range, v: unknown): string {
  const m = String(v ?? "").match(/^(\d+)-(\d+)$/);
  const a = m ? +m[1]! : NaN,
    b = m ? +m[2]! : NaN;
  const ok = m && rg.min <= a && a < b && b <= rg.max && (a - rg.min) % rg.step === 0 && (b - rg.min) % rg.step === 0;
  return ok ? `${a}-${b}` : `${rg.min}-${rg.min + rg.step}`;
}

export function rangePrice(rg: Range, pick: unknown): number {
  const [a = 0, b = 0] = rangePick(rg, pick).split("-").map(Number);
  const counts = new Array<number>(rg.brackets.length + 1).fill(0);
  for (let s = a; s < b; s += rg.step) {
    const i = rg.brackets.findIndex((k) => k.from <= s && s < k.to);
    counts[i < 0 ? rg.brackets.length : i]!++;
  }
  return counts.reduce((t, c, i) => t + c * (i < rg.brackets.length ? rg.brackets[i]!.rate : rg.rate), 0);
}

export function parseOptions(lines: ReadonlyArray<unknown> | null | undefined): OptionGroup[] {
  return (lines || [])
    .map((raw): OptionGroup | null => {
      const l = String(raw);
      const i = l.indexOf(":");
      if (i < 1) return null;
      let name = l.slice(0, i).trim();
      const rest = l.slice(i + 1);
      const addon = name.startsWith("+");
      if (addon) {
        name = name.slice(1).trim();
        if (!name) return null;
      }
      const range = addon ? null : parseRange(rest.trim());
      if (range) return { name, range, choices: [] };
      const choices = rest
        .split("|")
        .map((x) => x.trim())
        .filter(Boolean)
        .map((x): Choice => {
          const m = x.match(/^(.*?)\s*(?:\+\s*\$?(\d+(?:\.\d+)?)(%)?|[xX×]\s*(\d+(?:\.\d+)?))\s*$/);
          if (!m) return { label: x, kind: "add", amt: 0 };
          if (m[4]) return { label: m[1]!.trim(), kind: "mult", amt: +m[4] };
          return { label: m[1]!.trim(), kind: m[3] ? "pct" : "add", amt: +m[2]! };
        });
      return choices.length ? (addon ? { name, addon: true, choices } : { name, choices }) : null;
    })
    .filter((g): g is OptionGroup => g !== null);
}

const ticks = (g: OptionGroup, v: unknown): number[] =>
  [
    ...new Set(
      (Array.isArray(v) ? v : []).map(Number).filter((n) => Number.isInteger(n) && n >= 0 && n < g.choices.length),
    ),
  ].sort((a, b) => a - b);

/** Normalises picks against the groups: index, "from-to", or sorted unique ticks. */
export const pickedIdx = (groups: OptionGroup[], picks: Picks): Pick[] =>
  groups.map((g, i) =>
    g.range
      ? rangePick(g.range, (picks || [])[i])
      : g.addon
        ? ticks(g, (picks || [])[i])
        : Math.min(Math.max(+((picks || [])[i] as number) || 0, 0), g.choices.length - 1),
  );

type Priced = { data: { price?: unknown; options?: ReadonlyArray<unknown> } };

/** Preview unit price with the picked options, or null for "Quote" services. */
export function unitPrice(r: Priced, picks: Picks): number | null {
  const base = num(r.data.price);
  if (base === null) return null;
  const gs = parseOptions(r.data.options);
  let add = 0,
    mult = 1,
    pct = 0;
  const apply = (c: Choice | undefined) => {
    if (!c) return;
    if (c.kind === "add") add += c.amt;
    else if (c.kind === "pct") pct += c.amt;
    else mult *= c.amt;
  };
  pickedIdx(gs, picks).forEach((ci, i) => {
    const g = gs[i]!;
    if (g.range) {
      add += rangePrice(g.range, ci);
      return;
    }
    if (g.addon) {
      (ci as number[]).forEach((k) => apply(g.choices[k]));
      return;
    }
    apply(g.choices[ci as number]);
  });
  return Math.round((base * mult + add) * (1 + pct / 100) * 100) / 100;
}

/** What the database gets: the label (choice), "from-to" (range) or a list of labels (add-ons). */
export const optLabels = (r: Priced, picks: Picks): Array<string | string[]> => {
  const gs = parseOptions(r.data.options);
  return pickedIdx(gs, picks).map((ci, i) => {
    const g = gs[i]!;
    return g.range
      ? (ci as string)
      : g.addon
        ? (ci as number[]).map((k) => g.choices[k]!.label)
        : g.choices[ci as number]!.label;
  });
};

/** "Levels: 1 → 10 · Mode: Piloted · Extras: Stream" */
export const optText = (r: Priced, picks: Picks): string => {
  const gs = parseOptions(r.data.options);
  return pickedIdx(gs, picks)
    .map((ci, i) => {
      const g = gs[i]!;
      if (g.range) return `${g.name}: ${(ci as string).replace("-", " → ")}`;
      if (g.addon)
        return (ci as number[]).length
          ? `${g.name}: ${(ci as number[]).map((k) => g.choices[k]!.label).join(", ")}`
          : "";
      return `${g.name}: ${g.choices[ci as number]!.label}`;
    })
    .filter(Boolean)
    .join(" · ");
};

/** "+$5", "+10%", "×1.5" or "". */
export const choiceCost = (c: Choice): string =>
  c.kind === "add" && c.amt
    ? `+${money(c.amt)}`
    : c.kind === "pct"
      ? `+${c.amt}%`
      : c.kind === "mult"
        ? `×${c.amt}`
        : "";
