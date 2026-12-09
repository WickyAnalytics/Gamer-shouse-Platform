import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";

describe("public env", () => {
  it("only the five allowed NEXT_PUBLIC_ names are read in env.ts", () => {
    const src = readFileSync(new URL("../../src/lib/env.ts", import.meta.url), "utf8");
    const names = new Set([...src.matchAll(/NEXT_PUBLIC_[A-Z0-9_]+/g)].map((m) => m[0]));
    expect([...names].sort()).toEqual([
      "NEXT_PUBLIC_BASE_PATH",
      "NEXT_PUBLIC_SITE_URL",
      "NEXT_PUBLIC_SUPABASE_ANON_KEY",
      "NEXT_PUBLIC_SUPABASE_URL",
      "NEXT_PUBLIC_TURNSTILE_SITE_KEY",
    ]);
  });
  it("base path is normalised", async () => {
    process.env.NEXT_PUBLIC_BASE_PATH = "/Gamer-shouse-Platform/";
    const { env } = await import("@/lib/env");
    expect(env.NEXT_PUBLIC_BASE_PATH).toBe("/Gamer-shouse-Platform");
  });
});
