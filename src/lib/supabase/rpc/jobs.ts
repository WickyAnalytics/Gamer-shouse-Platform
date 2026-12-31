import { call } from "../rpc";
import type { IdentityState } from "./identity";
import type { OrderStage, StaffAction, WorkHold } from "./orders";

// 27_job_board.sql: the job board (decision D8). Boosters see open, paid jobs for their games without any customer
// details, apply, and an admin with the Orders permission accepts one. Every rule is checked again in SQL.

export type AssignmentMode = "apply" | "first_come";
export type JobLine = { title?: string; category?: string; qty: number; opts?: string; run?: boolean; eta?: string };
/** What a booster may know about a job before getting it: no customer, contacts, notes or order code. */
export type JobPublic = {
  id: string;
  /** a short, non-secret reference (the order code is a password for the track page, so it is never shown) */
  ref: string;
  game: string | null;
  game_name: string | null;
  category: string | null;
  created_at: string;
  lines: JobLine[];
  runs: number | null;
  seats: number | null;
  stage: OrderStage | null;
  eta: string | null;
  /** the booster's share with today's split rule (total minus the house percent, 0% until D6 is decided) */
  earnings: number;
  currency: string;
};
export type BoardJob = JobPublic & {
  applicants: number;
  /** the caller's own active application, if any */
  application_id: string | null;
  /** why the caller can't apply right now (null = they can) */
  problem: string | null;
  /** 52: until then only Legendary boosters see it */
  first_until?: string | null;
};
export type JobBoard = {
  mode: AssignmentMode;
  games: string[];
  active: number;
  max: number;
  jobs: BoardJob[];
  /** 52: Legendary boosters see a new job this many minutes before the others */
  rank?: "pro" | "elite" | "legendary";
  first_minutes?: number;
  identity?: IdentityState;
};
export type ApplicationStatus = "applied" | "accepted" | "declined" | "withdrawn" | "expired";
export type MyApplication = JobPublic & {
  application_id: string;
  status: ApplicationStatus;
  note: string | null;
  applied_at: string;
  decided_at: string | null;
  decision_note: string | null;
  assigned_to_me: boolean;
};
/** One of the caller's own jobs (47): a fixed list of fields. No order code, contacts, prices or total. */
export type MyJob = {
  id: string;
  ref: string;
  game: string | null;
  game_name: string | null;
  category: string | null;
  created_at: string;
  completed_at: string | null;
  lines: JobLine[];
  runs: number | null;
  seats: number | null;
  status: string;
  stage: OrderStage | null;
  /** the client's first name (null while the order is unpaid or closed) */
  client: string | null;
  notes: string | null;
  /** the job is running: the chat, the game login and the history answer */
  chat: boolean;
  actions: StaffAction[];
  earnings: number;
  payout: { amount: number | null; at: string | null } | null;
  /** 51: the booster said the work is paused or not started yet */
  hold?: { state: WorkHold; reason: string | null; at: string } | null;
  release_request: { id: string; reason: string | null; created_at: string } | null;
};
export type BoosterCard = {
  user_id: string;
  name: string;
  games: string[];
  rank: string | null;
  region: string | null;
  slug: string | null;
  active_jobs: number;
  max_jobs: number;
  max_override: number | null;
  completed_jobs: number;
  suspended: boolean;
};
export type Applicant = BoosterCard & {
  id: string;
  status: ApplicationStatus;
  note: string | null;
  created_at: string;
  decided_at: string | null;
  decision_note: string | null;
};
export type ReleaseRequest = BoosterCard & {
  id: string;
  status: "pending" | "approved" | "rejected" | "cancelled";
  reason: string | null;
  created_at: string;
  decided_at: string | null;
  decision_note: string | null;
};
export type OrderApplicants = { applications: Applicant[]; release_requests: ReleaseRequest[] };
export type JobSettings = {
  assignment_mode: AssignmentMode;
  max_active_jobs: number;
  updated_at: string;
  can_edit: boolean;
  /** 29_confirm_and_payout_gate.sql: days the client has to report a problem before the order confirms itself */
  protection_days?: number;
  /** 52: minutes a new job is only for Legendary boosters (0 = off) */
  first_access_minutes?: number;
};

export const jobBoard = () => call<"job_board", JobBoard>("job_board");
export const myJobApplications = () =>
  call<"my_job_applications", MyApplication[] | null>("my_job_applications").then((r) => r ?? []);
export const myJobs = () => call<"my_jobs", MyJob[] | null>("my_jobs").then((r) => r ?? []);
/** 47: the chat of the caller's own job. open = they may write (while they work on it). */
export const jobChat = (orderId: string) =>
  call<
    "job_chat",
    { open: boolean; messages: Array<{ id: number; sender: string; name: string | null; body: string; at: string }> }
  >("job_chat", { p_order: orderId });
export const jobChatPost = (orderId: string, body: string) =>
  call("job_chat_post", { p_order: orderId, p_body: body });
/** 47: what happened since the job became theirs, without prices or payments. */
export const jobHistory = (orderId: string) =>
  call<"job_history", Array<{ at: string; text: string }>>("job_history", { p_order: orderId });
export const applyForJob = (orderId: string, note?: string | null) =>
  call<"apply_for_job", { application_id: string; status: ApplicationStatus; assigned: boolean }>("apply_for_job", {
    p_order: orderId,
    p_note: note || undefined,
  });
export const withdrawApplication = (applicationId: string) =>
  call("withdraw_application", { p_application: applicationId });
/** Orders permission. */
export const acceptApplication = (applicationId: string) =>
  call("accept_application", { p_application: applicationId });
/** Orders permission. */
export const declineApplication = (applicationId: string, reason?: string | null) =>
  call("decline_application", { p_application: applicationId, p_reason: reason || undefined });
/** The assigned booster, after the job started. Before the start, use releaseJob (orders.ts). */
export const requestRelease = (orderId: string, reason?: string | null) =>
  call<"request_release", string>("request_release", { p_order: orderId, p_reason: reason || undefined });
/** Orders permission. */
export const approveRelease = (requestId: string, note?: string | null) =>
  call("approve_release", { p_request: requestId, p_note: note || undefined });
/** Orders permission. */
export const rejectRelease = (requestId: string, reason?: string | null) =>
  call("reject_release", { p_request: requestId, p_reason: reason || undefined });
/** Orders permission: applicants and release requests of one order. */
export const orderApplicants = (orderId: string) =>
  call<"order_applicants", OrderApplicants>("order_applicants", { p_order: orderId });
export const jobSettingsGet = () => call<"job_settings_get", JobSettings>("job_settings_get");
/** Settings permission. */
export const jobSettingsSave = (mode: AssignmentMode, maxActiveJobs: number) =>
  call<"job_settings_save", JobSettings>("job_settings_save", { p_mode: mode, p_max: maxActiveJobs });
/** Settings permission (29): the buyer protection period, 1–30 days. */
export const jobProtectionSave = (days: number) =>
  call<"job_protection_save", JobSettings>("job_protection_save", { p_days: days });
/** Settings permission (52): Legendary boosters see new jobs this many minutes earlier. 0 = off. */
export const jobFirstAccessSave = (minutes: number) =>
  call<"job_first_access_save", JobSettings>("job_first_access_save", { p_minutes: minutes });
/** Settings or Teams permission. null = the default limit; 0 = no new jobs for now. */
export const setBoosterMaxJobs = (userId: string, max: number | null) =>
  call("set_booster_max_jobs", { p_user: userId, p_max: max as number });
/** Settings, Teams or Orders permission: every booster of the main team, with games and workload. */
export const jobBoostersAdmin = () =>
  call<"job_boosters_admin", BoosterCard[] | null>("job_boosters_admin").then((r) => r ?? []);

/** Friendly text when the database update has not been run yet. */
export const jobsFriendly = (e: unknown) => {
  const m = (e as Error)?.message || String(e);
  return /could not find the function|does not exist|schema cache|PGRST202/i.test(m)
    ? "The job board needs the latest database update: run supabase/27_job_board.sql in Supabase → SQL Editor, then reload."
    : m;
};
