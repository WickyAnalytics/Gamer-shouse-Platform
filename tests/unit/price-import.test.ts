import { describe, expect, it } from "vitest";
import { parseTable, rowsToServices } from "@/features/catalog/editor/price-import";

describe("price import (legacy admin.rowsToServices)", () => {
  it("reads tab-separated rows with a header, quotes and $ prices", () => {
    const r = rowsToServices('Category\tService\tPrice\tETA\tNotes\nRaids\t"Full ""clear"""\t$12.5\t1 day\tfast\nDungeons\tKey run\tQuote\t\t');
    expect(r).toEqual([
      { category: "Raids", title: 'Full "clear"', price: "12.5", unit: "", eta: "1 day", notes: "fast", includes: [], badge: "", hot: false },
      { category: "Dungeons", title: "Key run", price: "", unit: "", eta: "", notes: "", includes: [], badge: "", hot: false },
    ]);
  });
  it("uses column order without a header, CSV too, and skips rows without a title", () => {
    expect(rowsToServices("A,Boost,10 USD,2h\n,,5").map((x) => [x.category, x.title, x.price, x.eta])).toEqual([["A", "Boost", "10", "2h"]]);
    expect(parseTable("a\tb\r\n\r\nc\td")).toEqual([["a", "b"], ["c", "d"]]);
  });
});
