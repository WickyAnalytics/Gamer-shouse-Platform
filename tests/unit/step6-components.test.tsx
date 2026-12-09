// The HTML-escaping tests of legacy phase4.test.js and trust.test.js that rendered HTML strings now render the React
// components (run list, service page, legal page, review card) to static markup.
import { describe, it, expect, vi, beforeEach } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";
import type { GameRow, ServiceRow, PageRow, Catalog } from "@/features/catalog/types";
import type { PageSeed } from "@/features/catalog/use-view";
import type { Run } from "@/features/runs/lib/runs";
import { USD } from "@/features/pricing/lib/money";

const ctx = { signed: false, admin: false, catalog: false, staff: false, platform: false, host: null, myTeams: [], booster: false, roles: false, support: false, initial: "" };
let admin = false;
vi.mock("@/features/auth/use-ctx", () => ({ useCtx: () => ({ ...ctx, admin, signed: admin }) }));
vi.mock("@/features/catalog/use-store", () => ({ useStore: () => ({ data: undefined }), STORE_KEY: ["store"] }));

const { RunsBox } = await import("@/features/runs/RunsBox");
const { ServicePage } = await import("@/features/product/ServicePage");
const { LegalPage } = await import("@/features/pages/LegalPage");
const { ReviewCard } = await import("@/features/trust/ReviewCard");
const { TrustReviewCard } = await import("@/features/trust/Profiles");

const html = (n: ReactNode) => renderToStaticMarkup(<QueryClientProvider client={new QueryClient()}>{n}</QueryClientProvider>);
const game = { id: "g1", kind: "game", visible: true, data: { slug: "g", name: "Game", accent: "#7fb2ff" } } as unknown as GameRow;
const svc = (options: string[]) =>
  ({ id: "s1", kind: "service", visible: true, data: { game: "g", title: "Raid <b>", category: "Raids", price: "100", options } }) as unknown as ServiceRow;
const catalog = (items: unknown[]) => ({ items, site: { id: "site", kind: "site", visible: true, data: {} }, source: "seed" }) as unknown as Catalog;
const seed = (items: unknown[], runs: unknown[] = []): PageSeed => ({ catalog: catalog(items), teams: [], runs: runs as PageSeed["runs"], reviews: null, boosters: [] });
const run = (): Run =>
  ({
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
  }) as unknown as Run;

beforeEach(() => {
  admin = false;
});

describe("run list (phase4)", () => {
  it("escapes run titles", () => {
    const h = html(<RunsBox st={{ items: [game] }} runs={[run()]} site={{}} o={{ game: "g" }} cur={USD} />);
    expect(h).toContain("Heroic &lt;script&gt;");
    expect(h).not.toContain("<script>");
  });
});

describe("service page (phase4)", () => {
  it("escapes admin text and shows add-ons as tick boxes", () => {
    const r = svc(["+Extras: <x> +5"]);
    (r.data as Record<string, unknown>).description = "<img src=x onerror=alert(1)>";
    (r.data as Record<string, unknown>).faq = ["Q<1> | A"];
    const h = html(<ServicePage seed={seed([game, r])} id="s1" />);
    expect(h).not.toContain("<img src=x");
    expect(h).toContain('type="checkbox"');
    expect(h).toContain("&lt;x&gt;");
    expect(h).toContain("Raid &lt;b&gt;");
  });
  it("shows not found for a hidden service to visitors", () => {
    const r = { ...svc([]), visible: false } as ServiceRow;
    expect(html(<ServicePage seed={seed([game, r])} id="s1" />)).toContain("Service not found");
  });
});

describe("pages and reviews (trust)", () => {
  const row = { id: "1", kind: "page", visible: false, data: { slug: "terms", title: "Terms <x>", body: "Hi <img src=x>" } } as unknown as PageRow;
  it("hides draft pages from visitors and shows a not-found page", () => {
    expect(html(<LegalPage seed={seed([])} slug="terms" />)).toContain("Page not found");
    expect(html(<LegalPage seed={seed([row])} slug="terms" />)).toContain("Page not found");
    admin = true;
    const h = html(<LegalPage seed={seed([row])} slug="terms" />);
    expect(h).toContain("Terms &lt;x&gt;");
    expect(h).toContain("Press Show");
    expect(h).not.toContain("<img src=x>");
  });
  it("review cards escape client text and show the verified badge", () => {
    const r = { id: "1", rating: 5, body: "<script>x</script>", author: "Gina L.", verified: true, team: { slug: "a", name: "A" }, reply: "Thanks", reply_by: "A" };
    for (const h of [html(<ReviewCard r={r} />), html(<TrustReviewCard r={r} />)]) {
      expect(h).toContain("&lt;script&gt;");
      expect(h).toContain("Verified order");
      expect(h).toContain("Reply from A");
    }
  });
});
