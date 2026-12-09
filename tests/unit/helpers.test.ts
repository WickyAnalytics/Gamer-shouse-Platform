import { describe, it, expect } from "vitest";
import { money, num, parseOptions, unitPrice } from "@/features/pricing";
import { esc } from "@/lib/html";
import { safeUrl } from "@/lib/url";

describe("num", () => {
  it("reads plain prices", () => {
    expect(num("20")).toBe(20);
    expect(num("$20")).toBe(20);
    expect(num(" $ 7.50 ")).toBe(7.5);
    expect(num(15)).toBe(15);
  });
  it("returns null for anything that is not a single price", () => {
    for (const v of ["", null, undefined, "Quote", "from 20", "20-30", "1,000", "$", "abc1", "20 / hour"])
      expect(num(v)).toBeNull();
  });
});
describe("money", () => {
  it("shows whole dollars without decimals", () => {
    expect(money(20)).toBe("$20");
    expect(money("5")).toBe("$5");
  });
  it("shows two decimals otherwise", () => {
    expect(money(7.5)).toBe("$7.50");
    expect(money(0.1 + 0.2)).toBe("$0.30");
  });
});
describe("esc", () => {
  it("escapes the five HTML characters", () => {
    expect(esc(`<a href="x" onclick='y'>&</a>`)).toBe(
      "&lt;a href=&quot;x&quot; onclick=&#39;y&#39;&gt;&amp;&lt;/a&gt;",
    );
  });
  it("handles null, numbers and objects", () => {
    expect(esc(null)).toBe("");
    expect(esc(undefined)).toBe("");
    expect(esc(0)).toBe("0");
  });
});
describe("safeUrl", () => {
  it("keeps http(s), mailto and image data URLs", () => {
    expect(safeUrl("https://discord.gg/abc")).toBe("https://discord.gg/abc");
    expect(safeUrl("mailto:a@b.co")).toBe("mailto:a@b.co");
    expect(safeUrl("data:image/png;base64,AAAA")).toBe("data:image/png;base64,AAAA");
  });
  it("blocks script and other schemes", () => {
    for (const u of [
      "javascript:alert(1)",
      " JavaScript:alert(1)",
      "data:text/html;base64,PHNjcmlwdD4=",
      "vbscript:x",
      "file:///etc/passwd",
      "data:image/svg+xml,<svg onload=alert(1)>",
    ])
      expect(safeUrl(u)).toBe("");
  });
  it("keeps relative paths and encodes them", () => {
    expect(safeUrl("assets/img/logo.webp")).toBe("assets/img/logo.webp");
    expect(safeUrl("a b.png")).toBe("a%20b.png");
    expect(safeUrl("")).toBe("");
  });
});
describe("parseOptions", () => {
  it("reads groups, choices and price changes", () => {
    expect(parseOptions(["Run type: Selfplay | Pilot +15 | Rush +20% | Double x2"])).toEqual([
      {
        name: "Run type",
        choices: [
          { label: "Selfplay", kind: "add", amt: 0 },
          { label: "Pilot", kind: "add", amt: 15 },
          { label: "Rush", kind: "pct", amt: 20 },
          { label: "Double", kind: "mult", amt: 2 },
        ],
      },
    ]);
  });
  it("skips lines without a group name or choices", () => {
    expect(parseOptions(["no colon", "Empty:", ":x | y"])).toEqual([]);
    expect(parseOptions(null)).toEqual([]);
  });
});
describe("unitPrice", () => {
  const svc = (price: string, options: string[]) => ({ data: { price, options } });
  it("adds, then multiplies, then applies percentages", () => {
    expect(unitPrice(svc("20", ["A: a | b +15"]), [1])).toBe(35);
    expect(unitPrice(svc("10", ["A: a | b x2", "B: a | b +5", "C: a | b +50%"]), [1, 1, 1])).toBe(37.5); // (10*2+5)*1.5
  });
  it("uses the first choice by default and clamps bad picks", () => {
    expect(unitPrice(svc("20", ["A: a | b +15"]), [])).toBe(20);
    expect(unitPrice(svc("20", ["A: a | b +15"]), [99])).toBe(35);
    expect(unitPrice(svc("20", ["A: a | b +15"]), ["x"])).toBe(20);
  });
  it("returns null for quote-only services", () => {
    expect(unitPrice(svc("Quote", ["A: a | b +15"]), [1])).toBeNull();
  });
  it("rounds to cents", () => {
    expect(unitPrice(svc("9.99", ["A: a | b +33.333%"]), [1])).toBe(13.32);
  });
});

import { optLabels, optText, parseRange, rangePick, rangePrice } from "@/features/pricing";
describe("range options", () => {
  it("parses min, max, step, rate and brackets", () => {
    expect(parseRange("range 0-2400 step 100 @ 12.5 | 1800-2100 @ 20")).toEqual({
      min: 0,
      max: 2400,
      step: 100,
      rate: 12.5,
      brackets: [{ from: 1800, to: 2100, rate: 20 }],
    });
    expect(parseRange("range 1-60")).toEqual({ min: 1, max: 60, step: 1, rate: 0, brackets: [] });
  });
  it("rejects bad ranges so they read as normal choices", () => {
    for (const s of ["range 1-10 step 4", "range 10-1", "range 1-10 | oops", "range 0-100000", "ranged 1-10"])
      expect(parseRange(s)).toBeNull();
    expect(parseOptions(["Bad: range 1-10 step 4 @ 2"])[0]?.choices[0]?.label).toBe("range 1-10 step 4 @ 2");
  });
  it("keeps picks inside the range and on a step", () => {
    const rg = parseRange("range 0-2400 step 100")!;
    expect(rangePick(rg, "1500-2000")).toBe("1500-2000");
    for (const bad of ["2000-1500", "1550-2000", "0-2500", "x", undefined, 3]) expect(rangePick(rg, bad)).toBe("0-100");
  });
  it("prices each step by its bracket", () => {
    const rg = parseRange("range 0-2400 step 100 @ 10 | 1800-2100 @ 20 | 2100-2400 @ 35")!;
    expect(rangePrice(rg, "1500-2400")).toBe(3 * 10 + 3 * 20 + 3 * 35);
    expect(unitPrice({ data: { price: "5", options: ["Rating: range 0-2400 step 100 @ 10"] } }, ["0-300"])).toBe(35);
  });
  it("shows and sends the pick", () => {
    const r = { data: { price: "5", options: ["Mode: Piloted | Selfplay", "Levels: range 1-45 @ 1"] } };
    expect(optText(r, [1, "5-20"])).toBe("Mode: Selfplay · Levels: 5 → 20");
    expect(optLabels(r, [1, "5-20"])).toEqual(["Selfplay", "5-20"]);
  });
});
