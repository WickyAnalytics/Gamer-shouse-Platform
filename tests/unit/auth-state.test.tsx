// @vitest-environment jsdom
// Phase 5: "who am I" in one call (30_my_context.sql), the auth store, password reset and the shared order helpers.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

const rpc = vi.hoisted(() => ({
  myContext: vi.fn(),
  isPlatformAdmin: vi.fn(),
  myAccess: vi.fn(),
  teamRole: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/auth", async (orig) => ({ ...(await orig<object>()), ...rpc }));
const reads = vi.hoisted(() => ({ myMemberships: vi.fn(), getProfile: vi.fn() }));
vi.mock("@/lib/supabase/table-reads", async (orig) => ({ ...(await orig<object>()), ...reads }));
const auth = vi.hoisted(() => ({ updateUser: vi.fn(), resetPasswordForEmail: vi.fn() }));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({ auth }) }));
vi.mock("@/lib/env", () => ({ backendEnabled: true, env: {} }));
const toast = vi.hoisted(() => vi.fn());
vi.mock("@/components/ui/Toast", () => ({ toast }));
vi.mock("@/features/spam/turnstile", () => ({ authToken: async () => null }));
const push = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, replace: push }) }));
vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));

import { loadMe, meKey, setMeClient, fetchMe } from "@/features/auth/me";
import { useAuth } from "@/features/auth/store";
import { requestPasswordReset, updatePassword } from "@/features/auth/actions";
import { ResetPage } from "@/features/auth/ResetPage";
import { AuthForm } from "@/features/auth/AuthForm";
import { orderKeys, jobKeys, pollEvery, POLL } from "@/features/orders/api";

const HOST = "team-1";
const ctx = (over: object = {}) => ({
  signed_in: true,
  user_id: "u1",
  email: "ann@x.test",
  host_team_id: HOST,
  platform: false,
  team_role: "booster",
  access: { active_perms: ["orders"] },
  memberships: [{ team_id: HOST, role: "booster", display_name: "Ann B" }],
  profile: { display_name: "Ann", discord: null, account_type: "team", discord_id: null },
  booster: { games: ["wow"], has_profile: true, active_jobs: 1, max_jobs: 3 },
  seller: null,
  ...over,
});

beforeEach(() => {
  setMeClient(null);
  useAuth.setState({
    session: null,
    team: null,
    role: null,
    memberships: [],
    access: {},
    profile: null,
    booster: null,
    seller: null,
    ready: true,
  });
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("loadMe: one call", () => {
  it("fills everything from my_context and makes no other calls", async () => {
    rpc.myContext.mockResolvedValue(ctx());
    const me = await loadMe("u1", "ann@x.test", HOST);
    expect(me.role).toBe("booster");
    expect(me.name).toBe("Ann B");
    expect(me.memberships).toHaveLength(1);
    expect(me.booster?.games).toEqual(["wow"]);
    expect(me.access.active_perms).toEqual(["orders"]);
    expect(rpc.isPlatformAdmin).not.toHaveBeenCalled();
    expect(rpc.myAccess).not.toHaveBeenCalled();
    expect(reads.myMemberships).not.toHaveBeenCalled();
  });
  it("uses the role from the main team's membership when team_role is empty", async () => {
    rpc.myContext.mockResolvedValue(ctx({ team_role: null }));
    expect((await loadMe("u1", "ann@x.test", HOST)).role).toBe("booster");
  });
  it("falls back to the five older calls before 30 is run", async () => {
    rpc.myContext.mockRejectedValue(new Error("Could not find the function public.my_context"));
    rpc.isPlatformAdmin.mockResolvedValue(true);
    rpc.myAccess.mockResolvedValue({ owner: true });
    rpc.teamRole.mockResolvedValue("owner");
    reads.myMemberships.mockResolvedValue([{ team_id: HOST, role: "owner", display_name: "Boss" }]);
    reads.getProfile.mockResolvedValue({ display_name: "Boss", discord: null, account_type: "team", discord_id: null });
    const me = await loadMe("u1", "boss@x.test", HOST);
    expect(me).toMatchObject({ isPlatform: true, role: "owner", name: "Boss", booster: null });
    expect(me.access.owner).toBe(true);
  });
  it("falls back to the older calls when the answer says nobody is signed in", async () => {
    rpc.myContext.mockResolvedValue({ signed_in: false, memberships: [] });
    rpc.isPlatformAdmin.mockResolvedValue(false);
    rpc.myAccess.mockResolvedValue({});
    rpc.teamRole.mockResolvedValue(null);
    reads.myMemberships.mockResolvedValue([]);
    reads.getProfile.mockResolvedValue(null);
    const me = await loadMe("u1", "a@x.test", HOST);
    expect(me.role).toBeNull();
    expect(me.memberships).toEqual([]);
  });
});

describe("the auth store", () => {
  const sign = (id: string) =>
    useAuth.setState({ session: { user: { id, email: `${id}@x.test` } } as never, team: { id: HOST } as never });
  it("loadRole puts the one answer in the store and returns the role", async () => {
    rpc.myContext.mockResolvedValue(ctx());
    sign("u1");
    expect(await useAuth.getState().loadRole()).toBe("booster");
    const s = useAuth.getState();
    expect(s.role).toBe("booster");
    expect(s.booster?.max_jobs).toBe(3);
    expect(s.profile?.display_name).toBe("Ann");
  });
  it("shares the answer through the query cache under ['me', uid]", async () => {
    const qc = new QueryClient();
    setMeClient(qc);
    rpc.myContext.mockResolvedValue(ctx());
    await fetchMe("u1", "ann@x.test", HOST);
    expect(qc.getQueryData(meKey("u1"))).toMatchObject({ role: "booster" });
  });
  it("ignores a late answer for a person who has since signed out or changed", async () => {
    let release: (v: unknown) => void = () => undefined;
    rpc.myContext.mockReturnValue(new Promise((r) => (release = r)));
    sign("u1");
    const p = useAuth.getState().loadRole();
    sign("u2"); // somebody else signed in while the first answer was on its way
    release(ctx());
    expect(await p).toBeNull();
    expect(useAuth.getState().role).toBeNull();
  });
  it("loadRole without a session or team clears everything", async () => {
    useAuth.setState({ role: "owner", booster: { games: [], has_profile: false, active_jobs: 0, max_jobs: 3 } });
    expect(await useAuth.getState().loadRole()).toBeNull();
    expect(useAuth.getState().role).toBeNull();
    expect(useAuth.getState().booster).toBeNull();
  });
  it("applyMe replaces the old role, so a role changed by an admin shows up", () => {
    useAuth.getState().applyMe({
      isPlatform: false,
      access: {},
      role: "booster",
      memberships: [],
      name: "A",
      profile: null,
      booster: null,
      seller: null,
    });
    useAuth.getState().applyMe({
      isPlatform: false,
      access: {},
      role: "admin",
      memberships: [],
      name: "A",
      profile: null,
      booster: null,
      seller: null,
    });
    expect(useAuth.getState().role).toBe("admin");
  });
});

describe("password reset", () => {
  it("asks Supabase for a link that comes back to /reset/", async () => {
    auth.resetPasswordForEmail.mockResolvedValue({ error: null });
    await requestPasswordReset("ann@x.test");
    const [email, opts] = auth.resetPasswordForEmail.mock.calls[0]!;
    expect(email).toBe("ann@x.test");
    expect(opts.redirectTo).toMatch(/\/reset\/$/);
  });
  it("gives the same answer whether or not the address has an account", async () => {
    auth.resetPasswordForEmail.mockResolvedValue({ error: { message: "User not found" } });
    await expect(requestPasswordReset("nobody@x.test")).resolves.toBeUndefined();
  });
  it("shows rate-limit errors", async () => {
    auth.resetPasswordForEmail.mockResolvedValue({ error: { message: "email rate limit exceeded" } });
    await expect(requestPasswordReset("a@x.test")).rejects.toThrow(/rate limit/);
  });
  it("updatePassword explains a reused password", async () => {
    auth.updateUser.mockResolvedValue({
      error: { message: "New password should be different from the old password." },
    });
    await expect(updatePassword("samesame1")).rejects.toThrow(/haven’t used before/);
  });

  it("the sign-in form has Forgot your password, and the reset form sends the link and shows the neutral message", async () => {
    auth.resetPasswordForEmail.mockResolvedValue({ error: null });
    render(<AuthForm onDone={vi.fn()} />);
    fireEvent.click(screen.getByRole("button", { name: "Forgot your password?" }));
    fireEvent.change(screen.getByLabelText("Email"), { target: { value: "ann@x.test" } });
    fireEvent.click(screen.getByRole("button", { name: "Send reset link" }));
    await waitFor(() => expect(auth.resetPasswordForEmail).toHaveBeenCalled());
    expect((await screen.findByRole("alert")).textContent).toMatch(/If that address has an account/);
    fireEvent.click(screen.getByRole("button", { name: "Back to sign in" }));
    expect(screen.getByRole("button", { name: "Sign in", hidden: false })).toBeTruthy();
  });
  it("create-account mode has no forgot link", () => {
    render(<AuthForm mode="up" onDone={vi.fn()} />);
    expect(screen.queryByRole("button", { name: "Forgot your password?" })).toBeNull();
  });

  it("/reset/ with a valid link (a session) asks for the new password twice and saves it", async () => {
    auth.updateUser.mockResolvedValue({ error: null });
    useAuth.setState({ ready: true, session: { user: { id: "u1" } } as never });
    render(<ResetPage />);
    fireEvent.change(screen.getByLabelText("New password"), { target: { value: "longenough1" } });
    fireEvent.change(screen.getByLabelText("New password again"), { target: { value: "different22" } });
    fireEvent.click(screen.getByRole("button", { name: "Save password" }));
    expect((await screen.findByRole("alert")).textContent).toMatch(/not the same/);
    expect(auth.updateUser).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText("New password again"), { target: { value: "longenough1" } });
    fireEvent.click(screen.getByRole("button", { name: "Save password" }));
    await waitFor(() => expect(auth.updateUser).toHaveBeenCalledWith({ password: "longenough1" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/"));
  });
  it("/reset/ without a session says the link has expired and points to sign in", () => {
    useAuth.setState({ ready: true, session: null });
    render(<ResetPage />);
    expect(screen.getByText("This link doesn’t work any more")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Go to sign in" }).getAttribute("href")).toBe("/login/");
    expect(screen.queryByLabelText("New password")).toBeNull();
  });
  it("/reset/ waits while the session is still loading", () => {
    useAuth.setState({ ready: false, session: null });
    render(<ResetPage />);
    expect(screen.queryByText("This link doesn’t work any more")).toBeNull();
  });
  it("has no axe violations", async () => {
    const axe = (await import("axe-core")).default;
    useAuth.setState({ ready: true, session: { user: { id: "u1" } } as never });
    render(
      <main>
        <ResetPage />
      </main>,
    );
    const r = await axe.run(document.body, {
      rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
    });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("shared order helpers", () => {
  it("builds the query keys in one place", () => {
    expect(orderKeys.list("u1")).toEqual(["orders", "u1"]);
    expect(orderKeys.track("GH-1")).toEqual(["track", "GH-1"]);
    expect(orderKeys.actions("u1")).toEqual(["order-actions", "u1"]);
    expect(jobKeys.board("u1")).toEqual(["job-board", "u1"]);
    expect(meKey("u1")).toEqual(["me", "u1"]);
    expect(meKey(undefined)).toEqual(["me", "none"]);
  });
  it("polls every N ms, but not while the tab is hidden", () => {
    const hidden = vi.spyOn(document, "hidden", "get");
    hidden.mockReturnValue(false);
    expect(pollEvery(POLL.normal)()).toBe(20_000);
    hidden.mockReturnValue(true);
    expect(pollEvery(POLL.normal)()).toBe(false);
    hidden.mockRestore();
  });
  it("wraps the provider for the form tests", () => {
    const qc = new QueryClient();
    render(<QueryClientProvider client={qc}>{null as ReactNode}</QueryClientProvider>);
  });
});
