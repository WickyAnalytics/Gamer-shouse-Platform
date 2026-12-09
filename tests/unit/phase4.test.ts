// Ported from legacy/source/tests/phase4.test.js: add-on options, runs in the cart, time zones.
// The HTML-escaping tests of the run list, checkout, vault form, cart drawer and service page now render the React
// components: see step6-components.test.tsx and step7-components.test.tsx.
import { describe, it, expect } from "vitest";
import { optLabels, optText, parseOptions, unitPrice } from "@/features/pricing";
import { cartItems, cartLines } from "@/features/cart/lib/cart";
import { runOpen, runPrice, runWhen, seatsLeft, utcToZoned, zonedToUtc, type Run } from "@/features/runs/lib/runs";
import type { GameRow, ItemRow, ServiceRow } from "@/features/catalog/types";

const svc = (options: string[], price = "100") =>
  ({
    id: "s1",
    kind: "service",
    visible: true,
    data: { game: "g", title: "Raid <b>", category: "Raids", price, options },
  }) as unknown as ServiceRow;
const game = {
  id: "g1",
  kind: "game",
  visible: true,
  data: { slug: "g", name: "Game", accent: "#7fb2ff" },
} as unknown as GameRow;
const run = (o: Partial<Run> = {}): Run => ({
  id: "r1",
  game: "g",
  title: "Heroic <script>",
  starts_at: new Date(Date.now() + 864e5).toISOString(),
  timezone: "Europe/Berlin",
  seats_total: 5,
  seats_taken: 3,
  price: 40,
  sale_price: 30,
  status: "scheduled",
  visible: true,
  ...o,
});
const items = (...r: unknown[]) => r as ItemRow[];

describe("add-on options", () => {
  it("parses a + group as add-ons", () => {
    expect(parseOptions(["+Extras: A +5 | B +10%"])[0]).toMatchObject({ name: "Extras", addon: true });
  });
  it("adds every ticked add-on and ignores bad ticks", () => {
    const r = svc(["Mode: Selfplay | Piloted +15%", "+Extras: Stream +10 | Priority +20% | VOD +5"]);
    expect(unitPrice(r, [1, [0, 1]])).toBe(148.5); // (100 + 10) × 1.35
    expect(unitPrice(r, [0, [9, -1, "x"]])).toBe(100);
    expect(optLabels(r, [1, [2, 0]])).toEqual(["Piloted", ["Stream", "VOD"]]);
    expect(optText(r, [0, []])).toBe("Mode: Selfplay");
  });
});
describe("runs", () => {
  it("prices a seat at the sale price and counts seats", () => {
    expect(runPrice(run())).toBe(30);
    expect(runPrice(run({ sale_price: null }))).toBe(40);
    expect(seatsLeft(run())).toBe(2);
  });
  it("closes past, started and cancelled runs", () => {
    expect(runOpen(run())).toBe(true);
    expect(runOpen(run({ starts_at: new Date(Date.now() - 1000).toISOString() }))).toBe(false);
    expect(runOpen(run({ status: "cancelled" }))).toBe(false);
    expect(runOpen(run({ starts_at: null }))).toBe(true);
  });
  it("shows flex runs and the team zone", () => {
    expect(runWhen(run({ starts_at: null, flex_note: "when full" }))).toBe("Flex start · when full");
    expect(runWhen(run())).toMatch(/Europe\/Berlin|Europe Berlin|^[^(]*$/);
  });
  it("puts seats in the cart, capped at the seats left, and sends {run, qty}", () => {
    const st = { items: items(game, svc([])), runs: [run()] };
    const lines = cartLines(st, game, { s1: 1, "run:r1": 9 }, {});
    expect(lines.map((l) => l.qty)).toEqual([1, 2]);
    expect(cartItems(lines)).toEqual([
      { id: "s1", qty: 1, opts: [] },
      { run: "r1", qty: 2 },
    ]);
    expect(cartLines({ ...st, runs: [run({ status: "cancelled" })] }, game, { "run:r1": 1 }, {})).toEqual([]);
  });
  it("converts a time typed in another zone to UTC and back", () => {
    expect(zonedToUtc("2027-01-15T20:00", "Europe/Berlin")).toBe("2027-01-15T19:00:00.000Z");
    expect(zonedToUtc("2027-07-15T20:00", "Europe/Berlin")).toBe("2027-07-15T18:00:00.000Z"); // summer time
    expect(zonedToUtc("2027-03-01T09:30", "America/New_York")).toBe("2027-03-01T14:30:00.000Z");
    expect(utcToZoned("2027-01-15T19:00:00.000Z", "Europe/Berlin")).toBe("2027-01-15T20:00");
    expect(zonedToUtc("", "UTC")).toBe(null);
  });
});
