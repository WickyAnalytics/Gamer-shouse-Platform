// @vitest-environment jsdom
// Phase 6 (T-18): the notification bell.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const rpc = vi.hoisted(() => ({ myNotifications: vi.fn(), notificationsRead: vi.fn() }));
vi.mock("@/lib/supabase/rpc/notifications", () => rpc);
vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: React.ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));

import { Bell, ago } from "@/features/notifications/Bell";
import { useAuth } from "@/features/auth/store";

const items = [
  {
    id: "n1",
    kind: "job_open",
    title: "New job: Aion 2",
    body: "Job J-ABC123 is open.",
    link: "/jobs/",
    created_at: new Date().toISOString(),
    read: false,
  },
  {
    id: "n2",
    kind: "paid_out",
    title: "Payout recorded",
    body: null,
    link: null,
    created_at: new Date(Date.now() - 3 * 3600_000).toISOString(),
    read: true,
  },
];
const mount = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Bell />
    </QueryClientProvider>,
  );
beforeEach(() => {
  useAuth.setState({ session: { user: { id: "u1" } } as never });
  rpc.myNotifications.mockResolvedValue({ unread: 1, items });
  rpc.notificationsRead.mockResolvedValue(1);
});
afterEach(() => {
  cleanup();
  vi.clearAllMocks();
  useAuth.setState({ session: null });
});

describe("bell", () => {
  it("says how many are unread, in its name", async () => {
    mount();
    expect(await screen.findByRole("button", { name: "Notifications: 1 unread" })).toBeTruthy();
  });
  it("shows nothing for a visitor, and nothing when the database has no notifications yet (31 not run)", async () => {
    useAuth.setState({ session: null });
    const { container, rerender } = mount();
    expect(container.innerHTML).toBe("");
    useAuth.setState({ session: { user: { id: "u1" } } as never });
    rpc.myNotifications.mockRejectedValue(new Error("Could not find the function public.my_notifications"));
    rerender(
      <QueryClientProvider client={new QueryClient()}>
        <Bell />
      </QueryClientProvider>,
    );
    await waitFor(() => expect(rpc.myNotifications).toHaveBeenCalled());
    expect(container.querySelector("button.hdr-bell")).toBeNull();
  });
  it("opens a list, marks the one you open as read, and Escape closes it", async () => {
    mount();
    const b = await screen.findByRole("button", { name: /Notifications/ });
    fireEvent.click(b);
    const panel = document.getElementById("bell-panel")!;
    expect(panel.hidden).toBe(false);
    expect(panel.querySelectorAll("li.new").length).toBe(1);
    expect(panel.textContent).toContain("Payout recorded");
    fireEvent.click(screen.getByRole("link", { name: /New job: Aion 2/ }));
    await waitFor(() => expect(rpc.notificationsRead).toHaveBeenCalledWith(["n1"]));
    fireEvent.click(b);
    fireEvent.keyDown(document, { key: "Escape" });
    expect(panel.hidden).toBe(true);
  });
  it("Mark all read sends no ids", async () => {
    mount();
    fireEvent.click(await screen.findByRole("button", { name: /Notifications/ }));
    fireEvent.click(screen.getByRole("button", { name: "Mark all read" }));
    await waitFor(() => expect(rpc.notificationsRead).toHaveBeenCalledWith(undefined));
  });
  it("is empty-friendly and has no accessibility violations", async () => {
    rpc.myNotifications.mockResolvedValue({ unread: 0, items: [] });
    mount();
    fireEvent.click(await screen.findByRole("button", { name: "Notifications" }));
    expect(screen.getByText(/Nothing yet/)).toBeTruthy();
    const axe = (await import("axe-core")).default;
    const r = await axe.run(document.body, {
      rules: { "color-contrast": { enabled: false }, region: { enabled: false } },
    });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("ago", () => {
  const now = Date.parse("2026-12-19T12:00:00Z");
  it.each([
    ["2026-12-19T11:59:40Z", "just now"],
    ["2026-12-19T11:55:00Z", "5 min ago"],
    ["2026-12-19T09:00:00Z", "3 h ago"],
    ["2026-12-17T12:00:00Z", "2 d ago"],
  ])("%s → %s", (iso, want) => expect(ago(iso, now)).toBe(want));
});
