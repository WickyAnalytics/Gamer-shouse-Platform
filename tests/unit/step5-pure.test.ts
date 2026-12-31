// New tests for pure helpers ported in steps 4–5 that the old suite didn't cover directly.
import { describe, expect, it, vi } from "vitest";
import { teamOffers } from "@/features/catalog/lib/catalog";
import { trackLink } from "@/features/checkout/lib/order-text";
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

describe("tracking link", () => {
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
