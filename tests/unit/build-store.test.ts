import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// The data the site is pre-rendered from. A published build (CI) must never fall back to the starter content.
const team = { id: "t1", slug: "gamers-house", name: "Shop", site_url: null, code_prefix: "GH" };
const loadTeam = vi.fn();
const rpc = vi.fn();
let hasDb = true;
vi.mock("server-only", () => ({}));
vi.mock("@/lib/supabase/build-client", () => ({ buildClient: () => (hasDb ? { rpc } : null) }));
vi.mock("@/lib/supabase/table-reads", () => ({
  loadTeam: () => loadTeam(),
  loadItems: async () => [],
  loadTeams: async () => [],
  loadRuns: async () => [],
}));

const build = async () => {
  vi.resetModules();
  const { getBuildStore } = await import("@/features/catalog/server");
  const p = getBuildStore();
  p.catch(() => undefined);
  await vi.runAllTimersAsync();
  return p;
};

beforeEach(() => {
  vi.useFakeTimers();
  vi.spyOn(console, "warn").mockImplementation(() => undefined);
  hasDb = true;
  loadTeam.mockReset().mockResolvedValue(team);
  rpc.mockReset().mockResolvedValue({ data: [], error: null });
  vi.stubEnv("CI", "");
  vi.stubEnv("STRICT_BUILD", "");
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.restoreAllMocks();
});

describe("build data", () => {
  it("on your own machine an unreachable database gives the starter content", async () => {
    loadTeam.mockRejectedValue(new Error("fetch failed"));
    expect((await build()).offline).toBe(true);
    expect(loadTeam).toHaveBeenCalledTimes(3);
  });
  it("in the published build the same failure stops the build", async () => {
    vi.stubEnv("CI", "true");
    loadTeam.mockRejectedValue(new Error("fetch failed"));
    await expect(build()).rejects.toThrow(/after 3 tries: fetch failed/);
  });
  it("one failed read is retried", async () => {
    vi.stubEnv("CI", "true");
    loadTeam.mockRejectedValueOnce(new Error("blip"));
    expect((await build()).offline).toBe(false);
    expect(loadTeam).toHaveBeenCalledTimes(2);
  });
  it("in the published build a failed list, a missing team or missing settings stop it too", async () => {
    vi.stubEnv("STRICT_BUILD", "1");
    rpc.mockResolvedValue({ data: null, error: { message: "boom" } });
    await expect(build()).rejects.toThrow("boom");
    loadTeam.mockResolvedValue(null);
    await expect(build()).rejects.toThrow("team was not found");
    hasDb = false;
    await expect(build()).rejects.toThrow("NEXT_PUBLIC_SUPABASE_URL");
  });
});
