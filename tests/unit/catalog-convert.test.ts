import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import { convertCatalog, toImport, type RawCatalog } from "@/features/catalog/lib/catalog-convert";
import { parseOptions } from "@/features/pricing";

const raw: RawCatalog & {
  other_games_default_categories: string[];
  catalog: Record<string, Array<{ services: Array<{ notes?: string }> }>>;
} = JSON.parse(readFileSync(new URL("../../legacy/blazingboost-catalog.json", import.meta.url), "utf8"));
const out = convertCatalog(raw);
describe("catalog file → import format", () => {
  it("keeps every game, with groups and Coming soon", () => {
    expect(out.games).toHaveLength(58);
    expect(out.games.filter((g) => g.group === "World of Warcraft")).toHaveLength(7);
    expect(out.games.every((g) => g.status)).toBe(true);
    expect(out.games.find((g) => g.slug === "aion-2")?.run_types).toEqual([
      "Full Clear",
      "Premium Loot Run",
      "Loot Sharing Run",
      "High Speed Run",
    ]);
  });
  it("gives other games the default categories and no services", () => {
    const albion = out.categories.filter((c) => c.game === "albion-online").map((c) => c.name);
    expect(albion).toEqual(raw.other_games_default_categories);
    expect(out.services.some((s) => s.game === "albion-online")).toBe(false);
  });
  it("writes our own text and keeps competitor data private", () => {
    for (const s of out.services) {
      expect(s.summary.length).toBeGreaterThan(10);
      expect(s.includes.length).toBeGreaterThan(0);
      expect(JSON.stringify({ ...s, ref_note: undefined }).toLowerCase()).not.toMatch(/blazing/);
      expect((s as { price?: unknown }).price).toBeUndefined();
    }
    const notes = raw.catalog["aion-2"]!.flatMap((c) => c.services)
      .map((s) => s.notes)
      .filter((n): n is string => !!n);
    for (const n of notes) expect(out.services.some((s) => s.summary === n || s.includes.includes(n))).toBe(false);
  });
  it("turns modes and hints into working options", () => {
    const lv = out.services.find((s) => s.title === "Character Leveling")!,
      rb = out.services.find((s) => s.title === "2v2 / 3v3 rating boost")!;
    expect(parseOptions(lv.options).map((g) => (g.range ? "range" : g.name))).toEqual(["Mode", "range"]);
    expect(parseOptions(rb.options)[1]?.range).toMatchObject({ min: 0, max: 2700, step: 100 });
    const raid = out.services.find((s) => s.title.startsWith("Current raid"))!;
    expect(parseOptions(raid.options).map((g) => g.name)).toEqual(["Difficulty", "Loot", "Bosses"]);
    expect(out.services.find((s) => s.title === "Abyssal Forge: Ludra")?.tags).toHaveLength(4);
  });
  it("passes a prepared file through unchanged", () => {
    expect(toImport(out)).toBe(out);
    expect(() => toImport({})).toThrow(/not a catalog/);
  });
});
