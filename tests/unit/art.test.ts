// The generated game art must be the same picture as the old site's (a frozen copy in tests/fixtures/legacy-art.js).
import { describe, expect, it } from "vitest";
import { gameArtSvg, teamBadgeOf } from "@/features/catalog/art/art";
// @ts-expect-error -- plain JS module from the old site, used only as the reference here
import { gameArt, teamBadge } from "../fixtures/legacy-art.js";

const GAMES = [
  { slug: "aion-2", name: "Aion 2", accent: "#7fb2ff" },
  { slug: "valorant", name: "Valorant", accent: "#ff4655" },
  { slug: "gta-v", name: "GTA V" },
  { slug: "cyberpunk", name: "Cyberpunk 2077", accent: "#f3e600" },
  { slug: "eve", name: "EVE Online", accent: "bad" },
  { slug: "x", name: "Something", art: "Cosmos" },
];

describe("game art", () => {
  for (const g of GAMES)
    it(`same scene for ${g.name}`, () => {
      const old: string = gameArt(g);
      const id = /id="(ga\d+-)s"/.exec(old)?.[1] ?? "";
      const { theme, svg } = gameArtSvg(g, id.slice(0, -1));
      expect(old).toContain(`t-${theme}`);
      expect(old).toContain(svg);
    });
  it("has no script or event attributes", () => {
    for (const g of GAMES) expect(gameArtSvg(g, "a1").svg).not.toMatch(/<script|\son[a-z]+=|javascript:/i);
  });
  it("team badges match", () => {
    for (const n of ["Gamers House", "Été Squad", "<b>", "x"]) {
      const { ini, hue } = teamBadgeOf(n);
      expect(teamBadge({ name: n })).toContain(`--h:${hue}`);
      expect(teamBadge({ name: n })).toContain(`>${ini.replace(/[<>&"]/g, "")}</span>`);
    }
  });
});
