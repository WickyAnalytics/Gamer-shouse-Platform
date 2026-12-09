// Ported from legacy/source/tests/trust.test.js (Phase 6A). mdLite is pure; the page and review-card tests render the
// React components: see step6-components.test.tsx.
import { describe, it, expect } from "vitest";
import { mdLite } from "@/lib/markdown";

describe("Phase 6A pages and reviews", () => {
  it("renders the Markdown subset and escapes everything else", () => {
    const h = mdLite(
      "# Terms\n\nHello **you** and *them*\n\n- one\n- two\n\n1. first\n\n<img src=x onerror=alert(1)> [ok](https://a.example/x?y=1&z=2) [bad](javascript:alert)",
    );
    expect(h).toContain("<h2>Terms</h2>");
    expect(h).toContain("<b>you</b>");
    expect(h).toContain("<i>them</i>");
    expect(h).toContain('<ul><li dir="auto">one</li>');
    expect(h).toContain("<ol>");
    expect(h).not.toContain("<img");
    expect(h).toContain('href="https://a.example/x?y=1&amp;z=2"');
    expect(h).not.toContain("javascript:");
  });
});
