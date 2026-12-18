// @vitest-environment jsdom
// Phase 5 (A1): the site reloads "who am I" on the auth events that can change it, and not on the ones that can't.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, waitFor, act } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

type Handler = (event: string, session: unknown) => void;
const h = vi.hoisted(() => ({ handler: null as null | ((e: string, s: unknown) => void), session: null as unknown }));
const rpc = vi.hoisted(() => ({ myContext: vi.fn() }));
vi.mock("@/lib/supabase/rpc/auth", async (orig) => ({ ...(await orig<object>()), ...rpc }));
vi.mock("@/lib/supabase/table-reads", async (orig) => ({
  ...(await orig<object>()),
  loadTeam: vi.fn(async () => ({ id: "team-1", slug: "gh", name: "GH" })),
}));
vi.mock("@/lib/supabase/client", () => ({
  supabase: () => ({
    auth: {
      getSession: async () => ({ data: { session: h.session } }),
      onAuthStateChange: (cb: Handler) => {
        h.handler = cb;
        return { data: { subscription: { unsubscribe: vi.fn() } } };
      },
    },
  }),
}));
vi.mock("@/lib/env", () => ({ backendEnabled: true, env: {} }));
vi.mock("@/features/checkout/claim", () => ({ claimPending: vi.fn() }));

import { AuthBootstrap } from "@/features/auth/AuthBootstrap";
import { useAuth } from "@/features/auth/store";

const me = (role: string) => ({
  signed_in: true,
  host_team_id: "team-1",
  team_role: role,
  access: {},
  memberships: [{ team_id: "team-1", role, display_name: "Ann" }],
  profile: null,
  booster: null,
  seller: null,
  platform: false,
});
const user = (id: string) => ({ user: { id, email: `${id}@x.test` } });
const mount = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <AuthBootstrap />
    </QueryClientProvider>,
  );
const fire = async (event: string, session: unknown) => {
  await act(async () => {
    h.handler!(event, session);
    await new Promise((r) => setTimeout(r, 10));
  });
};

beforeEach(() => {
  h.handler = null;
  h.session = null;
  useAuth.setState({ ready: false, session: null, team: null, role: null, memberships: [] });
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("auth events", () => {
  it("restores a saved session and loads the role once", async () => {
    h.session = user("u1");
    rpc.myContext.mockResolvedValue(me("booster"));
    mount();
    await waitFor(() => expect(useAuth.getState().role).toBe("booster"));
    expect(useAuth.getState().ready).toBe(true);
  });
  it("SIGNED_IN from another tab loads the new person's role", async () => {
    mount();
    await waitFor(() => expect(h.handler).not.toBeNull());
    await waitFor(() => expect(useAuth.getState().ready).toBe(true));
    rpc.myContext.mockResolvedValue(me("admin"));
    await fire("SIGNED_IN", user("u2"));
    await waitFor(() => expect(useAuth.getState().role).toBe("admin"));
    expect(useAuth.getState().session?.user.id).toBe("u2");
  });
  it("SIGNED_IN for the same person (a tab regaining focus) does not reload", async () => {
    h.session = user("u1");
    rpc.myContext.mockResolvedValue(me("booster"));
    mount();
    await waitFor(() => expect(useAuth.getState().role).toBe("booster"));
    const calls = rpc.myContext.mock.calls.length;
    await fire("SIGNED_IN", user("u1"));
    expect(rpc.myContext.mock.calls.length).toBe(calls);
  });
  it("USER_UPDATED and MFA_CHALLENGE_VERIFIED reload the role (the access level changed)", async () => {
    h.session = user("u1");
    rpc.myContext.mockResolvedValue(me("booster"));
    mount();
    await waitFor(() => expect(useAuth.getState().role).toBe("booster"));
    rpc.myContext.mockResolvedValue(me("admin"));
    await fire("MFA_CHALLENGE_VERIFIED", user("u1"));
    await waitFor(() => expect(useAuth.getState().role).toBe("admin"));
    rpc.myContext.mockResolvedValue(me("owner"));
    await fire("USER_UPDATED", user("u1"));
    await waitFor(() => expect(useAuth.getState().role).toBe("owner"));
  });
  it("TOKEN_REFRESHED only swaps the session, without a reload", async () => {
    h.session = user("u1");
    rpc.myContext.mockResolvedValue(me("booster"));
    mount();
    await waitFor(() => expect(useAuth.getState().role).toBe("booster"));
    const calls = rpc.myContext.mock.calls.length;
    await fire("TOKEN_REFRESHED", { user: { id: "u1", email: "u1@x.test" }, access_token: "new" });
    expect(rpc.myContext.mock.calls.length).toBe(calls);
    expect((useAuth.getState().session as unknown as { access_token: string }).access_token).toBe("new");
  });
  it("SIGNED_OUT clears the role at once", async () => {
    h.session = user("u1");
    rpc.myContext.mockResolvedValue(me("booster"));
    mount();
    await waitFor(() => expect(useAuth.getState().role).toBe("booster"));
    await fire("SIGNED_OUT", null);
    expect(useAuth.getState().role).toBeNull();
    expect(useAuth.getState().session).toBeNull();
    expect(useAuth.getState().memberships).toEqual([]);
  });
});
