import { describe, expect, it } from "vitest";
import { hashToPath } from "@/lib/routes";

// Every old address in docs/MIGRATION_INVENTORY.md §2 and §3 (payments return URLs, Discord links).
const CASES: Array<[string, string | null]> = [
  ["#/", "/"],
  ["#/game/aion-2", "/game/aion-2/"],
  ["#/service/0b6c3c1e-7d2a-4c1e-9f4e-1a2b3c4d5e6f", "/service/0b6c3c1e-7d2a-4c1e-9f4e-1a2b3c4d5e6f/"],
  ["#/track", "/track/"],
  ["#/track/gh-3f9a27c1", "/track/?code=GH-3F9A27C1"],
  ["#/track/GH-3F9A27C1/paid", "/track/?code=GH-3F9A27C1&pay=paid"],
  ["#/track/GH-3F9A27C1/pending", "/track/?code=GH-3F9A27C1&pay=pending"],
  ["#/track/GH-3F9A27C1/cancelled", "/track/?code=GH-3F9A27C1&pay=cancelled"],
  ["#/track/GH-3F9A27C1/failed", "/track/?code=GH-3F9A27C1&pay=failed"],
  ["#/team/gamers-house", "/team/gamers-house/"],
  ["#/booster/mira", "/booster/mira/"],
  ["#/me/profile", "/me/profile/"],
  ["#/trust", "/trust/reviews/"],
  ["#/trust/disputes", "/trust/disputes/"],
  ["#/trust/payments", "/trust/payments/"],
  ["#/trust/pages", "/trust/pages/"],
  ["#/page/guarantee", "/page/guarantee/"],
  ["#/page/cookies", "/page/cookies/"],
  ["#/pages", "/pages/"],
  ["#/dashboard", "/dashboard/"],
  ["#/jobs", "/jobs/"],
  ["#/hub", "/hub/"],
  ["#/admin", "/admin/"],
  ["#/account", "/account/"],
  ["#/design", "/design/"],
  ["#/roles", "/roles/"],
  ["#/roles/security", "/roles/?tab=security"],
  ["#/support", "/support/"],
  ["#/support/settings", "/support/?tab=settings"],
  [
    "#/support/inbox/0b6c3c1e-7d2a-4c1e-9f4e-1a2b3c4d5e6f",
    "/support/?tab=inbox&thread=0b6c3c1e-7d2a-4c1e-9f4e-1a2b3c4d5e6f",
  ],
  ["#/unknown-thing", "/"],
  ["#admin", "/login/"],
  ["#faq", null],
  ["", null],
];

describe("old #/ links", () => {
  for (const [from, to] of CASES) it(`${from || "(none)"} → ${to}`, () => expect(hashToPath(from)).toBe(to));
});
