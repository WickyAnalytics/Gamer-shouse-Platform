// Ported from legacy/source/tests/redesign.test.js (Phase 3: game page tools, currency, homepage sections, kit, search).
import { describe, it, expect } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createElement } from "react";
import { etaMin, sortServices, modesOf } from "@/features/catalog/lib/catalog";
import { searchAll } from "@/features/catalog/lib/search";
import type { ItemRow, ServiceRow } from "@/features/catalog/types";
import { currencies, pmoney } from "@/features/pricing";
import { homeOrder, HOME_SECTIONS } from "@/features/homepage/lib/sections";
import { onColor } from "@/lib/color";
import { fmtLeft } from "@/lib/format";
import { AutoBadge } from "@/components/ui/Badge";
import { RatingStars } from "@/components/ui/RatingStars";

const svc = (title: string, price: string, eta: string, extra: Record<string, unknown> = {}) =>
  ({
    id: title,
    kind: "service",
    visible: true,
    data: { game: "g", category: "C", title, price, eta, ...extra },
  }) as unknown as ServiceRow;
describe("game page tools", () => {
  it("reads start times", () => {
    expect(etaMin("15–30 min")).toBe(15);
    expect(etaMin("1-2 h")).toBe(60);
    expect(etaMin("2 days")).toBe(2880);
    expect(etaMin("Starts in 1–24 h")).toBe(60);
    expect(etaMin("soon")).toBeNull();
  });
  it("sorts by price and speed, quotes last", () => {
    const rows = [svc("a", "20", "2 days"), svc("b", "Quote", "5 min"), svc("c", "5", "1 h")];
    expect(sortServices(rows, "low").map((r) => r.id)).toEqual(["c", "a", "b"]);
    expect(sortServices(rows, "high").map((r) => r.id)).toEqual(["a", "c", "b"]);
    expect(sortServices(rows, "fast").map((r) => r.id)).toEqual(["b", "c", "a"]);
  });
  it("finds Selfplay / Piloted in options", () => {
    expect(modesOf(svc("x", "1", "", { options: ["Mode: Piloted | Selfplay +20%"] }))).toEqual(["selfplay", "piloted"]);
    expect(modesOf(svc("y", "1", ""))).toEqual([]);
  });
});
describe("display currency", () => {
  it("parses the admin list and converts for display only", () => {
    const c = currencies({ currencies: ["EUR | 0.92 | €", "bad line", "XX | 0 | x", "usd | 1 | $"] });
    expect(c.map((x) => x.code)).toEqual(["USD", "EUR"]);
    // the old code kept the currency in a module variable (setCurrency); the new pmoney takes it as an argument
    expect(pmoney(10, c[1])).toBe("€9.20");
    expect(pmoney(100, c[1])).toBe("€92");
    expect(pmoney(10, c[0])).toBe("$10");
  });
});
describe("homepage sections", () => {
  it("keeps saved order, hides with !, appends new sections", () => {
    const o = homeOrder({ home_sections: ["faq", "!hero", "nope", "faq"] });
    expect(o[0]).toEqual({ k: "faq", on: true });
    expect(o[1]).toEqual({ k: "hero", on: false });
    expect(o).toHaveLength(HOME_SECTIONS.length);
    expect(homeOrder({}).find((x) => x.k === "runs")?.on).toBe(false);
  });
});
describe("kit", () => {
  it("picks readable text colours", () => {
    expect(onColor("#ff4fa3")).toBe("#140a1f");
    expect(onColor("#3b1a78")).toBe("#fff");
    expect(onColor("bad")).toBe("#fff");
  });
  it("formats countdowns and escapes", () => {
    expect(fmtLeft(90061000)).toBe("1d 01:01:01");
    expect(fmtLeft(-1)).toBe("ended");
    expect(renderToStaticMarkup(createElement(AutoBadge, { text: "<b>hot</b>" }))).toContain("&lt;b&gt;");
    expect(renderToStaticMarkup(createElement(RatingStars, { value: 9 }))).toContain('aria-label="5 out of 5 stars"');
  });
});
describe("global search", () => {
  const items = [
    { id: "g1", kind: "game", visible: true, data: { slug: "wow", name: "WoW Midnight", group: "World of Warcraft" } },
    { id: "g2", kind: "game", visible: false, data: { slug: "hid", name: "Hidden Game" } },
    { ...svc("Gladiator", "50", ""), data: { game: "wow", category: "PvP", title: "Gladiator", price: "50" } },
    {
      id: "s2",
      kind: "service",
      visible: false,
      data: { game: "wow", category: "PvP", title: "Secret gladiator", price: "1" },
    },
  ] as unknown as ItemRow[];
  const st = { items };
  it("finds games, services and teams but nothing hidden", () => {
    const r = searchAll(
      st,
      { admin: false },
      [
        { slug: "t", name: "Gladiator Squad", listed: true },
        { slug: "u", name: "Gladiator Unlisted", listed: false },
      ],
      "gladi",
    )!;
    expect(r.s.map((x) => x.data.title)).toEqual(["Gladiator"]);
    expect(r.t.map((x) => x.name)).toEqual(["Gladiator Squad"]);
    expect(searchAll(st, { admin: false }, [], "hidden")?.g).toEqual([]);
    expect(searchAll(st, { admin: false }, [], "warcraft")?.g[0]?.data.slug).toBe("wow");
    expect(searchAll(st, { admin: false }, [], "g")).toBeNull();
  });
});
