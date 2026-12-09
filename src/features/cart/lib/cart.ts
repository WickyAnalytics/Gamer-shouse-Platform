// Cart lines and totals (legacy render.cartLines/cartItems/cartSum/totalText). Pure. The total shown is a preview;
// create_order prices everything again in the database.
import { money } from "@/features/pricing/lib/money";
import { optLabels, optText, unitPrice, type Picks } from "@/features/pricing/lib/options";
import { servicesOf } from "@/features/catalog/lib/catalog";
import type { Catalog, GameRow, ServiceRow } from "@/features/catalog/types";
import { runOpen, runPrice, runWhen, seatsLeft, type Run } from "@/features/runs/lib/runs";

export type CartLine = {
  r: Pick<ServiceRow, "id"> & { data: { title?: string } };
  run?: Run;
  qty: number;
  p: number | null;
  opts: Array<string | string[]>;
  optText: string;
};
export type GameCart = Record<string, number>;

/** cart[game] = { serviceId: qty, "run:<runId>": seats } */
export const cartLines = (
  st: Pick<Catalog, "items"> & { runs?: Run[] },
  g: GameRow,
  cart: GameCart,
  picks: Record<string, Picks> = {},
): CartLine[] => [
  ...servicesOf(st, g.data.slug)
    .filter((r) => cart[r.id])
    .map((r) => ({
      r,
      qty: cart[r.id]!,
      p: unitPrice(r, picks[r.id]),
      opts: optLabels(r, picks[r.id]),
      optText: optText(r, picks[r.id]),
    })),
  ...Object.keys(cart)
    .filter((k) => k.startsWith("run:"))
    .map((k) => ({ k, run: (st.runs ?? []).find((x) => "run:" + x.id === k) }))
    .filter((x): x is { k: string; run: Run } => !!x.run && x.run.game === g.data.slug && runOpen(x.run))
    .map(({ k, run }) => ({
      r: { id: k, data: { title: run.title } },
      run,
      qty: Math.min(cart[k]!, Math.max(seatsLeft(run), 1)),
      p: runPrice(run),
      opts: [],
      optText: [runWhen(run), run.difficulty, run.region].filter(Boolean).join(" · ") + " · seat",
    })),
];
export type OrderItem = { run: string; qty: number } | { id: string; qty: number; opts: Array<string | string[]> };
export const cartItems = (lines: CartLine[]): OrderItem[] =>
  lines.map((l) => (l.run ? { run: l.run.id, qty: l.qty } : { id: l.r.id, qty: l.qty, opts: l.opts }));
export const cartSum = (lines: CartLine[]) => ({
  total: lines.reduce((s, l) => s + (l.p ?? 0) * l.qty, 0),
  quotes: lines.filter((l) => l.p === null).length,
  count: lines.reduce((s, l) => s + l.qty, 0),
});
export const totalText = (sum: ReturnType<typeof cartSum>) =>
  (sum.total ? money(+sum.total.toFixed(2)) : sum.quotes ? "Quote" : "$0") +
  (sum.total && sum.quotes ? ` + ${sum.quotes} to quote` : "");
