// @vitest-environment jsdom
// Phase 3: the booster Jobs page and the admin applicants list (27_job_board.sql). The database decides who may apply,
// who sees what and which buttons exist; these test that the screens show it, never show customer details on the board,
// and call the right functions.
import { describe, it, expect, vi, afterEach, beforeEach } from "vitest";
import { render, cleanup, screen, fireEvent, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { ReactNode } from "react";

const st = vi.hoisted(() => ({ memberships: [{ team_id: "t1" }] as unknown[], role: null as string | null }));
vi.mock("@/features/auth/store", () => {
  const get = () => ({ ready: true, session: { user: { id: "b1" } }, role: st.role, memberships: st.memberships, access: {}, isPlatform: false, team: null, profile: null, meFor: "b1" });
  const useAuth = (sel?: (s: unknown) => unknown) => (sel ? sel(get()) : get());
  useAuth.getState = get;
  return { useAuth, can: () => false };
});
vi.mock("@/features/catalog/use-store", () => ({ useStore: () => ({ data: { catalog: { source: "db" } } }) }));
vi.mock("@/lib/ui-store", () => ({ useUi: (sel: (s: unknown) => unknown) => sel({ openLogin: vi.fn() }) }));
vi.mock("@/lib/supabase/client", () => ({ supabase: () => ({}) }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ replace: vi.fn() }), usePathname: () => "/jobs/" }));
vi.mock("next/link", () => ({
  default: ({ href, children, ...p }: { href: string; children: ReactNode }) => (
    <a href={href} {...p}>
      {children}
    </a>
  ),
}));
const toast = vi.hoisted(() => vi.fn());
vi.mock("@/components/ui/Toast", () => ({ toast }));
const api = vi.hoisted(() => ({
  jobBoard: vi.fn(),
  myJobApplications: vi.fn(),
  myJobs: vi.fn(),
  applyForJob: vi.fn(),
  withdrawApplication: vi.fn(),
  requestRelease: vi.fn(),
  orderApplicants: vi.fn(),
  acceptApplication: vi.fn(),
  declineApplication: vi.fn(),
  approveRelease: vi.fn(),
  rejectRelease: vi.fn(),
}));
vi.mock("@/lib/supabase/rpc/jobs", async (orig) => ({ ...(await orig<object>()), ...api }));
const orders = vi.hoisted(() => ({ startJob: vi.fn(), releaseJob: vi.fn() }));
vi.mock("@/lib/supabase/rpc/orders", async (orig) => ({ ...(await orig<object>()), ...orders }));

import { JobsPage, MyJobCard } from "@/features/jobs/JobsPage";
import { Applicants } from "@/features/jobs/Applicants";
import type { BoardJob, JobBoard, MyJob, OrderApplicants } from "@/lib/supabase/rpc/jobs";

const wrap = (ui: ReactNode) => {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={qc}>{ui}</QueryClientProvider>);
};
const job = (p: Partial<BoardJob> = {}): BoardJob => ({
  id: "o-1",
  ref: "J-ABC123",
  game: "wow",
  game_name: "World of Warcraft",
  category: null,
  created_at: new Date(Date.now() - 3600_000).toISOString(),
  lines: [{ title: "Mythic dungeon", qty: 2, opts: "Keys: 10", eta: "1 day" }],
  runs: 1,
  seats: null,
  stage: "open",
  eta: "1 day",
  earnings: 30,
  currency: "USD",
  applicants: 0,
  application_id: null,
  problem: null,
  ...p,
});
const board = (p: Partial<JobBoard> = {}): JobBoard => ({ mode: "apply", games: ["wow"], active: 0, max: 3, jobs: [job()], ...p });

beforeEach(() => {
  Object.values(api).forEach((f) => f.mockReset());
  Object.values(orders).forEach((f) => f.mockReset());
  toast.mockReset();
  api.myJobApplications.mockResolvedValue([]);
  api.myJobs.mockResolvedValue([]);
  st.memberships = [{ team_id: "t1" }];
  st.role = null;
});
afterEach(cleanup);

describe("Jobs page: the board", () => {
  it("shows the job without any customer details, with earnings and the applicant count", async () => {
    api.jobBoard.mockResolvedValue(board({ jobs: [job({ applicants: 2 })] }));
    wrap(<JobsPage />);
    expect(await screen.findByText("World of Warcraft")).toBeTruthy();
    expect(screen.getByText("J-ABC123")).toBeTruthy();
    expect(screen.getByText("Mythic dungeon")).toBeTruthy();
    expect(screen.getByText("Keys: 10")).toBeTruthy();
    expect(screen.getByText("2 boosters applied")).toBeTruthy();
    expect(screen.getByText("$30")).toBeTruthy();
    expect(screen.getByText(/Starts within 1 day/)).toBeTruthy();
    // the board never carries a customer name, contact or order code
    expect(document.body.textContent).not.toMatch(/GH-|@|Discord:/);
    expect(screen.getByText("0/3")).toBeTruthy();
  });
  it("applies with the optional note", async () => {
    api.jobBoard.mockResolvedValue(board());
    api.applyForJob.mockResolvedValue({ application_id: "a1", status: "applied", assigned: false });
    wrap(<JobsPage />);
    fireEvent.change(await screen.findByPlaceholderText(/When you can start/), { target: { value: "tonight" } });
    fireEvent.click(screen.getByRole("button", { name: "Apply" }));
    await waitFor(() => expect(api.applyForJob).toHaveBeenCalledWith("o-1", "tonight"));
    expect(toast).toHaveBeenCalledWith(expect.stringMatching(/Applied/));
  });
  it("first come, first served: one button, no note", async () => {
    api.jobBoard.mockResolvedValue(board({ mode: "first_come" }));
    api.applyForJob.mockResolvedValue({ application_id: "a1", status: "accepted", assigned: true });
    wrap(<JobsPage />);
    fireEvent.click(await screen.findByRole("button", { name: "Take this job" }));
    expect(screen.queryByPlaceholderText(/When you can start/)).toBeNull();
    await waitFor(() => expect(api.applyForJob).toHaveBeenCalledWith("o-1", ""));
  });
  it("after applying: Withdraw instead of Apply", async () => {
    api.jobBoard.mockResolvedValue(board({ jobs: [job({ application_id: "a9", applicants: 1, problem: "You already applied for this job" })] }));
    api.withdrawApplication.mockResolvedValue(null);
    wrap(<JobsPage />);
    expect(await screen.findByText("You applied")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Apply" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Withdraw" }));
    await waitFor(() => expect(api.withdrawApplication).toHaveBeenCalledWith("a9"));
  });
  it("says why a booster can't apply (from the database)", async () => {
    api.jobBoard.mockResolvedValue(board({ active: 3, jobs: [job({ problem: "You have 3 active jobs and the most is 3. Finish one first" })] }));
    wrap(<JobsPage />);
    expect(await screen.findByText(/You have 3 active jobs and the most is 3/)).toBeTruthy();
    expect(screen.getByRole("status").textContent).toMatch(/the most you can hold/);
    expect(screen.queryByRole("button", { name: "Apply" })).toBeNull();
  });
  it("no games: points to the profile instead of an empty list", async () => {
    api.jobBoard.mockResolvedValue(board({ games: [], jobs: [] }));
    wrap(<JobsPage />);
    expect(await screen.findByText("Add your games first")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Add my games" }).getAttribute("href")).toBe("/me/profile/");
  });
  it("tells non-boosters the board is for boosters", () => {
    st.memberships = [];
    st.role = "support"; // signed in with a staff role but in no team (the gate waits for the role first)
    wrap(<JobsPage />);
    expect(screen.getByText(/The job board is for approved boosters/)).toBeTruthy();
    expect(api.jobBoard).not.toHaveBeenCalled();
  });
  it("explains a missing database update", async () => {
    api.jobBoard.mockRejectedValue(new Error("Could not find the function public.job_board without parameters"));
    wrap(<JobsPage />);
    expect((await screen.findByRole("alert")).textContent).toMatch(/27_job_board\.sql/);
  });
  it("my applications: status and the admin's reason", async () => {
    api.jobBoard.mockResolvedValue(board());
    api.myJobApplications.mockResolvedValue([
      { ...job(), application_id: "a1", status: "declined", note: "tonight", applied_at: new Date().toISOString(), decided_at: null, decision_note: "need a higher rank", assigned_to_me: false },
    ]);
    wrap(<JobsPage />);
    fireEvent.click(await screen.findByRole("tab", { name: /My applications/ }));
    expect(await screen.findByText("Not picked")).toBeTruthy();
    expect(screen.getByText("need a higher rank")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Withdraw" })).toBeNull();
  });
});

describe("Jobs page: my jobs use the database's buttons", () => {
  const mine = (p: Partial<MyJob> = {}): MyJob => ({
    id: "o-1",
    ref: "J-ABC123",
    game: "wow",
    game_name: "World of Warcraft",
    category: null,
    client: "Ann",
    notes: null,
    lines: [{ title: "Mythic dungeon", qty: 1 }],
    runs: null,
    seats: null,
    chat: true,
    payout: null,
    status: "pending",
    created_at: new Date().toISOString(),
    completed_at: null,
    stage: "assigned",
    actions: ["start_job", "release_job"],
    earnings: 30,
    release_request: null,
    ...p,
  });
  const shown = () => [...document.querySelectorAll("[data-jact]")].map((b) => b.getAttribute("data-jact"));
  it("assigned: Start and Release, with the client's first name only (47)", async () => {
    const refresh = vi.fn(async () => {});
    orders.startJob.mockResolvedValue(null);
    wrap(<MyJobCard j={mine()} refresh={refresh} />);
    expect(shown()).toEqual(["start", "release"]);
    expect(screen.getByText("Ann")).toBeTruthy();
    expect(document.querySelector('[data-job-fold="chat"]')).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Start work" }));
    await waitFor(() => expect(orders.startJob).toHaveBeenCalledWith("o-1"));
    await waitFor(() => expect(refresh).toHaveBeenCalled());
  });
  it("running: Send proof and Ask to release (no instant release)", async () => {
    vi.spyOn(window, "prompt").mockReturnValue("family emergency");
    api.requestRelease.mockResolvedValue("r1");
    wrap(<MyJobCard j={mine({ status: "in_progress", stage: "in_progress", actions: ["request_release", "send_proof"] })} refresh={async () => {}} />);
    expect(shown()).toEqual(["proof", "request-release"]);
    fireEvent.click(screen.getByRole("button", { name: "Ask to release" }));
    await waitFor(() => expect(api.requestRelease).toHaveBeenCalledWith("o-1", "family emergency"));
  });
  it("finished and paid: what was paid, no chat", () => {
    wrap(<MyJobCard j={mine({ status: "completed", stage: "paid_out", actions: [], chat: false, payout: { amount: 18, at: new Date().toISOString() } })} refresh={async () => {}} />);
    expect(document.querySelector("[data-job-paid]")!.textContent).toMatch(/Paid to you: \$18/);
    expect(document.querySelector('[data-job-fold="chat"]')).toBeNull();
    expect(shown()).toEqual([]);
  });
  it("a pending release request is shown and has no second button", () => {
    wrap(
      <MyJobCard
        j={mine({ status: "in_progress", stage: "in_progress", actions: ["send_proof"], release_request: { id: "r1", reason: "x", created_at: new Date().toISOString() } })}
        refresh={async () => {}}
      />,
    );
    expect(screen.getByRole("status").textContent).toMatch(/You asked to give this job back/);
    expect(shown()).toEqual(["proof"]);
  });
});

describe("admin: applicants in the order details", () => {
  const data = (p: Partial<OrderApplicants> = {}): OrderApplicants => ({
    applications: [
      { id: "a1", user_id: "b1", name: "Board One", games: ["wow"], rank: "Gladiator", region: null, slug: null, active_jobs: 1, max_jobs: 3, max_override: null, completed_jobs: 7, suspended: false, status: "applied", note: "tonight", created_at: new Date().toISOString(), decided_at: null, decision_note: null },
      { id: "a2", user_id: "b2", name: "Board Two", games: [], rank: null, region: null, slug: null, active_jobs: 0, max_jobs: 3, max_override: null, completed_jobs: 0, suspended: false, status: "withdrawn", note: null, created_at: new Date().toISOString(), decided_at: new Date().toISOString(), decision_note: null },
    ],
    release_requests: [],
    ...p,
  });
  it("lists active applicants with games, rank and workload; Accept calls the database", async () => {
    api.orderApplicants.mockResolvedValue(data());
    api.acceptApplication.mockResolvedValue(null);
    const changed = vi.fn();
    wrap(<Applicants orderId="o-1" canAccept canRelease={false} onChanged={changed} />);
    expect(await screen.findByText("Board One")).toBeTruthy();
    expect(screen.getByText(/Gladiator/)).toBeTruthy();
    expect(screen.getByText(/1\/3 active jobs · 7 completed/)).toBeTruthy();
    expect(screen.getByText(/plays wow/)).toBeTruthy();
    expect(screen.getByText("Earlier applications (1)")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Accept Board One" }));
    await waitFor(() => expect(api.acceptApplication).toHaveBeenCalledWith("a1"));
    await waitFor(() => expect(changed).toHaveBeenCalled());
  });
  it("Decline asks for an optional reason", async () => {
    vi.spyOn(window, "prompt").mockReturnValue("need a higher rank");
    api.orderApplicants.mockResolvedValue(data());
    api.declineApplication.mockResolvedValue(null);
    wrap(<Applicants orderId="o-1" canAccept canRelease={false} onChanged={() => {}} />);
    fireEvent.click(await screen.findByRole("button", { name: "Decline" }));
    await waitFor(() => expect(api.declineApplication).toHaveBeenCalledWith("a1", "need a higher rank"));
  });
  it("without the permission: the list, no buttons", async () => {
    api.orderApplicants.mockResolvedValue(data());
    wrap(<Applicants orderId="o-1" canAccept={false} canRelease={false} onChanged={() => {}} />);
    expect(await screen.findByText("Board One")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Accept/ })).toBeNull();
  });
  it("release request: Approve and Reject", async () => {
    vi.spyOn(window, "confirm").mockReturnValue(true);
    vi.spyOn(window, "prompt").mockReturnValue("");
    api.orderApplicants.mockResolvedValue(
      data({
        applications: [],
        release_requests: [
          { id: "r1", user_id: "b1", name: "Board One", games: ["wow"], rank: null, region: null, slug: null, active_jobs: 1, max_jobs: 3, max_override: null, completed_jobs: 0, suspended: false, status: "pending", reason: "family emergency", created_at: new Date().toISOString(), decided_at: null, decision_note: null },
        ],
      }),
    );
    api.approveRelease.mockResolvedValue(null);
    wrap(<Applicants orderId="o-1" canAccept={false} canRelease onChanged={() => {}} />);
    expect(await screen.findByText(/family emergency/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Approve release" }));
    await waitFor(() => expect(api.approveRelease).toHaveBeenCalledWith("r1", null));
  });
  it("has no axe violations", async () => {
    api.orderApplicants.mockResolvedValue(data());
    wrap(
      <main>
        <Applicants orderId="o-1" canAccept canRelease onChanged={() => {}} />
      </main>,
    );
    await screen.findByText("Board One");
    const axe = (await import("axe-core")).default;
    const r = await axe.run(document.body, { rules: { "color-contrast": { enabled: false }, region: { enabled: false } } });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});

describe("Jobs page accessibility", () => {
  it("has no axe violations on the board", async () => {
    api.jobBoard.mockResolvedValue(board({ jobs: [job(), job({ id: "o-2", ref: "J-DEF456", application_id: "a1" })] }));
    wrap(
      <main>
        <JobsPage />
      </main>,
    );
    await screen.findByText("J-DEF456");
    const axe = (await import("axe-core")).default;
    const r = await axe.run(document.body, { rules: { "color-contrast": { enabled: false }, region: { enabled: false } } });
    expect(r.violations.map((v) => v.id)).toEqual([]);
  });
});
