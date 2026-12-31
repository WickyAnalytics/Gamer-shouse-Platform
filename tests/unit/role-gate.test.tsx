// @vitest-environment jsdom
// The page guard, the sign-in page and signing out (roles and routing, phase 3).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, render, screen } from "@testing-library/react";
import type { ReactNode } from "react";

const nav = vi.hoisted(() => ({ replace: vi.fn(), push: vi.fn(), path: "/dashboard/" }));
vi.mock("next/navigation", () => {
  const router = { replace: nav.replace, push: nav.push };
  return { useRouter: () => router, usePathname: () => nav.path };
});
vi.mock("next/link", () => ({ default: ({ href, children, ...p }: { href: string; children: ReactNode }) => <a href={href} {...p}>{children}</a> }));
vi.mock("@/features/spam/turnstile", () => ({ authToken: async () => null }));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({ auth: { signOut: async () => ({}) } }) }));

import { RoleGate } from "@/features/auth/RoleGate";
import { AuthPage } from "@/features/auth/AuthPage";
import { signOut } from "@/features/auth/actions";
import { setMeClient } from "@/features/auth/me";
import { useAuth } from "@/features/auth/store";
import { rememberWorkspace } from "@/lib/workspace";
import { QueryClient } from "@tanstack/react-query";

const BLANK = { ready: true, session: null, role: null, memberships: [], isPlatform: false, access: {}, seller: null, meFor: null, meFailed: false };
const as = (over: object = {}) => useAuth.setState({ ...BLANK, session: { user: { id: "u1", email: "a@x.test" } } as never, meFor: "u1", ...over });
const private_ = vi.fn(() => <p>PRIVATE</p>);
const Private = () => private_();
const gate = (path = "/dashboard/") => render(<RoleGate path={path} title="Orders desk"><Private /></RoleGate>);

beforeEach(() => {
  useAuth.setState(BLANK);
  nav.path = "/dashboard/";
  window.history.replaceState({}, "", "/dashboard/");
  localStorage.clear();
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

describe("RoleGate", () => {
  it("is quiet while the session or the role is loading: no message, no private content, no redirect", () => {
    useAuth.setState({ ready: false });
    const a = gate();
    expect(a.container.textContent).toBe("");
    act(() => as({ meFor: null }));
    expect(a.container.textContent).toBe("");
    act(() => as({ meFor: "somebody-else", isPlatform: true }));
    expect(a.container.textContent).toBe("");
    expect(private_).not.toHaveBeenCalled();
    expect(nav.replace).not.toHaveBeenCalled();
  });
  it("signed out: goes to the sign-in page with the way back, without the part after #", () => {
    nav.path = "/support/";
    window.history.replaceState({}, "", "/support/?tab=inbox#k=secret");
    gate("/support/?tab=inbox");
    expect(nav.replace).toHaveBeenCalledWith("/login/?next=" + encodeURIComponent("/support/?tab=inbox"));
    expect(private_).not.toHaveBeenCalled();
  });
  it("wrong role: stays, says who it is for, and offers the person's own page", () => {
    as();
    gate();
    expect(screen.getByText(/for team leaders, support and admins/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Go to My orders" }).getAttribute("href")).toBe("/account/");
    expect(nav.replace).not.toHaveBeenCalled();
    expect(private_).not.toHaveBeenCalled();
  });
  it("opens for the right role and closes when the role is taken away", () => {
    as({ access: { role: "admin", active_perms: ["orders"] } });
    gate();
    expect(screen.getByText("PRIVATE")).toBeTruthy();
    act(() => as());
    expect(screen.queryByText("PRIVATE")).toBeNull();
  });
  it("two-factor needed: says so and links to the code page with the way back", () => {
    as({ access: { role: "owner", perms: ["orders"], active_perms: [], needs_mfa: true, mfa_required: true, mfa_ok: false } });
    gate();
    expect(screen.getByRole("link", { name: "Enter my code" }).getAttribute("href")).toBe("/two-factor/?next=%2Fdashboard%2F");
  });
  it("suspended: says so and offers support and the person's own orders", () => {
    as({ access: { suspended: true }, memberships: [{ team_id: "t", role: "booster", display_name: null }] });
    gate("/jobs/");
    expect(screen.getByText(/account is suspended/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Contact support" }).getAttribute("data-open-chat")).toBe("human");
  });
  it("offline: says the account could not be checked instead of calling the person a stranger", () => {
    as({ meFor: null, meFailed: true });
    gate();
    expect(screen.getByRole("alert").textContent).toMatch(/couldn’t check your account/);
  });
});

describe("the sign-in page for somebody who is signed in", () => {
  const open = (search = "") => {
    window.history.replaceState({}, "", "/login/" + search);
    render(<AuthPage mode="in" />);
  };
  it("goes to their first page, a safe next address, or the workspace they used last", () => {
    as({ access: { role: "admin", active_perms: ["orders"] }, memberships: [{ team_id: "t", role: "booster", display_name: null }] });
    open();
    expect(nav.replace).toHaveBeenLastCalledWith("/dashboard/");
    cleanup();
    open("?next=%2Ftrust%2Fdisputes%2F");
    expect(nav.replace).toHaveBeenLastCalledWith("/trust/disputes/");
    cleanup();
    rememberWorkspace("u1", "booster");
    open("?next=https%3A%2F%2Fevil.test");
    expect(nav.replace).toHaveBeenLastCalledWith("/jobs/");
    cleanup();
    rememberWorkspace("another-person", "booster");
    open();
    expect(nav.replace).toHaveBeenLastCalledWith("/dashboard/");
  });
  it("waits until the role is known", () => {
    as({ meFor: null });
    open();
    expect(nav.replace).not.toHaveBeenCalled();
  });
  it("keeps the form when the session arrives while signing in, so the two-factor code can still be asked", () => {
    open();
    expect(screen.getByLabelText("Password")).toBeTruthy();
    act(() => as());
    expect(screen.getByLabelText("Password")).toBeTruthy();
    expect(nav.replace).not.toHaveBeenCalled();
  });
});

describe("signing out", () => {
  it("clears the role, every private answer and the saved chat; the public storefront stays", async () => {
    const qc = new QueryClient();
    setMeClient(qc);
    as({ isPlatform: true });
    qc.setQueryData(["orders", "u1"], ["secret"]);
    qc.setQueryData(["me", "u1"], {});
    qc.setQueryData(["store", "u1"], "with hidden rows");
    qc.setQueryData(["store", null], "public");
    localStorage.setItem("gh_chat", "{}");
    await signOut();
    expect(qc.getQueryCache().getAll().map((q) => q.queryKey)).toEqual([["store", null]]);
    expect(localStorage.getItem("gh_chat")).toBeNull();
    expect(useAuth.getState()).toMatchObject({ session: null, isPlatform: false, meFor: null });
    setMeClient(null);
  });
});
