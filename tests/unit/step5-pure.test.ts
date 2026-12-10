// New tests for pure helpers ported in steps 4–5 that the old suite didn't cover directly.
import { describe, expect, it, vi } from "vitest";
import { teamOffers } from "@/features/catalog/lib/catalog";
import { cartLines } from "@/features/cart/lib/cart";
import { orderText, trackLink } from "@/features/checkout/lib/order-text";
import type { GameRow, ItemRow } from "@/features/catalog/types";
import { mediaUrl } from "@/lib/url";
import { esc } from "@/lib/html";

describe("teamOffers", () => {
  it("matches by slug and treats an empty list as all games", () => {
    expect(teamOffers({ games: ["Aion 2", "WoW Midnight"] }, "aion-2")).toBe(true);
    expect(teamOffers({ games: ["WoW Midnight"] }, "aion-2")).toBe(false);
    expect(teamOffers({ games: [] }, "aion-2")).toBe(true);
    expect(teamOffers({}, "aion-2")).toBe(true);
  });
});

describe("order text", () => {
  const game = { id: "g1", kind: "game", visible: true, data: { slug: "g", name: "Game" } } as unknown as GameRow;
  const svc = { id: "s1", kind: "service", visible: true, data: { game: "g", title: "Raid", category: "R", price: "20", options: ["Mode: Selfplay | Piloted +5"] } };
  it("lists lines, total, contact and the new tracking address", () => {
    const lines = cartLines({ items: [game, svc] as unknown as ItemRow[] }, game, { s1: 2 }, { s1: [1] });
    const t = orderText(game, lines, { name: "Ana", discord: "ana#1", plan: "upfront" }, "GH-1", "", "https://x.test");
    expect(t).toContain("New Game order GH-1");
    expect(t).toContain("- Raid (Mode: Piloted) x2: $50");
    expect(t).toContain("Team: no preference (the owner picks)");
    expect(t).toContain("Payment: I will pay before the work starts");
    expect(t).toMatch(/Track: https:\/\/x\.test.*\/track\/\?code=GH-1$/);
    expect(t).not.toMatch(/\n\n\n/);
  });
  it("puts the GitHub Pages folder in the tracking link", () => {
    vi.stubEnv("NEXT_PUBLIC_BASE_PATH", "/Gamer-shouse-Platform");
    expect(trackLink("GH-2", "https://a.io")).toBe("https://a.io/Gamer-shouse-Platform/track/?code=GH-2");
    vi.unstubAllEnvs();
  });
});

describe("mediaUrl", () => {
  it("resolves old relative picture paths from the site root and keeps full addresses", () => {
    vi.stubEnv("NEXT_PUBLIC_BASE_PATH", "/Gamer-shouse-Platform");
    expect(mediaUrl("assets/img/logo.webp")).toBe("/Gamer-shouse-Platform/assets/img/logo.webp");
    expect(mediaUrl("./assets/img/a b.png")).toBe("/Gamer-shouse-Platform/assets/img/a%20b.png");
    expect(mediaUrl("https://x.supabase.co/storage/v1/object/public/site/a.webp")).toBe("https://x.supabase.co/storage/v1/object/public/site/a.webp");
    expect(mediaUrl("javascript:alert(1)")).toBe("");
    vi.unstubAllEnvs();
  });
  it("esc escapes quotes for attributes", () => expect(esc(`"'`)).toBe("&quot;&#39;"));
});
