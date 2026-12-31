"use client";
import { jobKeys, POLL as PollMs, pollEvery } from "@/features/orders/api";
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { TabBar } from "@/components/ui/Tabs";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { useAuth } from "@/features/auth/store";
import { CustomLinks } from "./CustomLinks";
import { RoleGate } from "@/features/auth/RoleGate";
import { money } from "@/features/pricing/lib/money";
import { releaseJob, setJobHold, startJob, type WorkHold } from "@/lib/supabase/rpc/orders";
import {
  applyForJob,
  jobBoard,
  jobHistory,
  jobsFriendly,
  myJobApplications,
  myJobs,
  requestRelease,
  withdrawApplication,
  type ApplicationStatus,
  type BoardJob,
  type JobBoard,
  type JobPublic,
  type MyApplication,
  type MyJob,
} from "@/lib/supabase/rpc/jobs";
import { MyEarningsPanel } from "@/features/ledger/Ledger";
import { IdentityNotice } from "@/features/identity/IdentityNotice";
import { StageBadge } from "@/features/orders/StageBadge";
import { openCloseout, openSendProof } from "@/features/orders/dashboard/Closeout";
import { VaultStaff } from "@/features/orders/dashboard/VaultStaff";
import { OrderChat } from "@/features/orders/OrderChat";
import { ago, fmt } from "@/features/orders/types";

// The booster Jobs page (27_job_board.sql, decision D8): the job board (open, paid jobs for your games, without any
// customer details), your applications, and your own jobs with their buttons. The database decides everything; this page
// shows it and refreshes every 30 s while it is open (no Realtime).
type Tab = "board" | "applications" | "jobs" | "earnings" | "links";
const POLL = pollEvery(PollMs.jobs);

export function JobsPage() {
  return (
    <RoleGate path={routes.jobs()} title="Jobs">
      <Jobs />
    </RoleGate>
  );
}

function Jobs() {
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const [tab, setTab] = useState<Tab>("board");
  const board = useQuery({ queryKey: jobKeys.board(uid), queryFn: jobBoard, refetchInterval: POLL, retry: false });
  const apps = useQuery({
    queryKey: jobKeys.applications(uid),
    queryFn: myJobApplications,
    refetchInterval: POLL,
    retry: false,
  });
  const jobs = useQuery({ queryKey: jobKeys.mine(uid), queryFn: myJobs, refetchInterval: POLL, retry: false });
  const err = board.error ?? apps.error ?? jobs.error;
  const activeApps = (apps.data ?? []).filter((a) => a.status === "applied").length;
  const openJobs = (jobs.data ?? []).filter((j) => j.status === "pending" || j.status === "in_progress").length;
  return (
    <section className="wrap jobs" aria-labelledby="jobs-h">
      <div className="jobs-head">
        <div>
          <h1 id="jobs-h">Jobs</h1>
          <p className="muted">
            {board.data?.mode === "first_come"
              ? "First come, first served: taking a job gives it to you straight away."
              : "Apply for the jobs you want. An admin picks the booster, then the job shows under My jobs."}
          </p>
        </div>
        {board.data ? (
          <p className="ah-score jobs-load" aria-label={`${board.data.active} of ${board.data.max} active jobs`}>
            {board.data.active}/{board.data.max} <small>active jobs</small>
          </p>
        ) : null}
      </div>
      {err ? (
        <p className="err" role="alert">
          {jobsFriendly(err)}
        </p>
      ) : null}
      <IdentityNotice state={board.data?.identity} what="take jobs and make custom links" />
      <TabBar<Tab>
        label="Jobs"
        value={tab}
        onChange={setTab}
        items={[
          ["board", `Job board${board.data ? ` (${board.data.jobs.length})` : ""}`],
          ["applications", `My applications${activeApps ? ` (${activeApps})` : ""}`],
          ["jobs", `My jobs${openJobs ? ` (${openJobs})` : ""}`],
          ["earnings", "My earnings"],
          ["links", "Custom links"],
        ]}
      />
      <div
        className="jobs-body"
        role="tabpanel"
        aria-label={
          tab === "board"
            ? "Job board"
            : tab === "applications"
              ? "My applications"
              : tab === "earnings"
                ? "My earnings"
                : tab === "links"
                  ? "Custom links"
                  : "My jobs"
        }
      >
        {tab === "board" ? <Board q={board} /> : null}
        {tab === "applications" ? <Applications list={apps.data} loading={apps.isPending} /> : null}
        {tab === "jobs" ? <MyJobsList list={jobs.data} loading={jobs.isPending} /> : null}
        {tab === "earnings" ? <MyEarningsPanel /> : null}
        {tab === "links" ? <CustomLinks /> : null}
      </div>
    </section>
  );
}

function useRefresh() {
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  return () =>
    Promise.all([
      qc.refetchQueries({ queryKey: jobKeys.board(uid) }),
      qc.refetchQueries({ queryKey: jobKeys.applications(uid) }),
      qc.refetchQueries({ queryKey: jobKeys.mine(uid) }),
    ]);
}

async function attempt(fn: () => Promise<unknown>, ok: string, after: () => Promise<unknown>) {
  try {
    await fn();
    toast(ok);
  } catch (e) {
    toast(jobsFriendly(e), true);
  } finally {
    await after().catch(() => {});
  }
}

/** Game, lines with their options, posted time, ETA: the same for the board and the applications. */
export function JobFacts({ j }: { j: JobPublic }) {
  return (
    <>
      <div className="job-top">
        <h2>{j.game_name || j.game || "Custom request"}</h2>
        <span className="ah-px" title="Job reference (not the order code)">
          {j.ref}
        </span>
      </div>
      <ul className="job-lines">
        {j.lines.map((l, i) => (
          <li key={i}>
            <b>{l.title || "Service"}</b> ×{l.qty}
            {l.run ? <span className="muted"> · scheduled run</span> : null}
            {l.opts ? <small>{l.opts}</small> : null}
          </li>
        ))}
      </ul>
      <p className="job-meta muted">
        Posted {ago(j.created_at)}
        {j.eta ? <> · Starts within {j.eta}</> : null}
        {j.runs && j.runs > 1 ? <> · {j.runs} runs</> : null}
      </p>
    </>
  );
}

const Earnings = ({ v }: { v: number }) => (
  <p className="job-pay">
    <span>You receive</span> <b>{money(+(+v).toFixed(2))}</b>
  </p>
);

function Board({ q }: { q: { data?: JobBoard; isPending: boolean } }) {
  const b = q.data;
  if (q.isPending)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  if (!b) return null;
  if (!b.games.length)
    return (
      <EmptyState
        title="Add your games first"
        text="The board shows jobs for the games you play. Add them to your public profile (for example: World of Warcraft, AION 2)."
        action={
          <Link className={btn("primary")} href={routes.myProfile()}>
            Add my games
          </Link>
        }
      />
    );
  const full = b.active >= b.max;
  const first = b.first_minutes ?? 0;
  return (
    <>
      <p className="muted jobs-games">
        Showing jobs for: <b>{b.games.join(", ")}</b> ·{" "}
        <Link href={routes.myProfile()} className="link-btn">
          change my games
        </Link>
      </p>
      {full ? (
        <p className="notice" role="status">
          You have {b.active} active jobs, the most you can hold at once. Finish one (send proof and get it checked)
          before you take another.
        </p>
      ) : null}
      {first && b.rank ? (
        <p className="muted" data-first-access>
          {b.rank === "legendary"
            ? `You are Legendary: you see new jobs ${first} minutes before the others.`
            : `Legendary boosters see new jobs ${first} minutes earlier.`}
        </p>
      ) : null}
      {!b.jobs.length ? (
        <EmptyState
          title="No open jobs right now"
          text="New paid orders for your games show up here. This page checks again every 30 seconds."
        />
      ) : (
        <ul className="job-grid">
          {b.jobs.map((j) => (
            <li key={j.id}>
              <BoardCard j={j} mode={b.mode} />
            </li>
          ))}
        </ul>
      )}
      <p className="muted job-foot">
        &quot;You receive&quot; is your share of what the customer paid. The notes and the chat with the client open
        once the job is yours.
      </p>
    </>
  );
}

export function BoardCard({ j, mode }: { j: BoardJob; mode: JobBoard["mode"] }) {
  const refresh = useRefresh();
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState("");
  const mine = !!j.application_id;
  const blocked = !mine && j.problem;
  const take = mode === "first_come";
  return (
    <article className="ah-panel job-card" data-job={j.ref} aria-label={`Job ${j.ref}`}>
      <JobFacts j={j} />
      {j.first_until ? (
        <p>
          <span className="ah-stage is-done" data-first>
            First access: only Legendary boosters see this now
          </span>
        </p>
      ) : null}
      <p className="muted">
        {j.applicants === 0
          ? "No applicants yet"
          : j.applicants === 1
            ? "1 booster applied"
            : `${j.applicants} boosters applied`}
      </p>
      <Earnings v={j.earnings} />
      {mine ? (
        <div className="row l">
          <span className="ah-stage is-work">You applied</span>
          <button
            type="button"
            className={btn("ghost sm")}
            disabled={busy}
            data-jact="withdraw"
            onClick={async () => {
              setBusy(true);
              await attempt(() => withdrawApplication(j.application_id!), "Application withdrawn", refresh);
              setBusy(false);
            }}
          >
            Withdraw
          </button>
        </div>
      ) : blocked ? (
        <p className="job-why">{j.problem}</p>
      ) : (
        <form
          className="job-apply"
          onSubmit={async (e) => {
            e.preventDefault();
            setBusy(true);
            await attempt(
              () => applyForJob(j.id, note),
              take
                ? "The job is yours and in progress. Find it under My jobs."
                : "Applied. An admin will pick a booster soon.",
              refresh,
            );
            setBusy(false);
          }}
        >
          {!take ? (
            <label>
              Note for the admin <span className="muted">(optional)</span>
              <textarea
                rows={2}
                maxLength={500}
                value={note}
                onChange={(e) => setNote(e.target.value)}
                placeholder="When you can start, your rank…"
              />
            </label>
          ) : null}
          <button className={btn("p1 sm")} disabled={busy} data-jact="apply">
            {take ? "Take this job" : "Apply"}
          </button>
        </form>
      )}
    </article>
  );
}

const APP_LABEL: Record<ApplicationStatus, string> = {
  applied: "Waiting for an admin",
  accepted: "Accepted: the job is yours",
  declined: "Not picked",
  withdrawn: "Withdrawn",
  expired: "Closed",
};
const APP_TONE: Record<ApplicationStatus, string> = {
  applied: "is-work",
  accepted: "is-done",
  declined: "is-end",
  withdrawn: "is-end",
  expired: "is-end",
};

function Applications({ list, loading }: { list?: MyApplication[]; loading: boolean }) {
  const refresh = useRefresh();
  if (loading)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  if (!list?.length)
    return (
      <EmptyState
        title="No applications yet"
        text="Apply for a job on the Job board. Your applications and their answers show here."
      />
    );
  return (
    <ul className="job-grid">
      {list.map((a) => (
        <li key={a.application_id}>
          <article className="ah-panel job-card" aria-label={`Application for job ${a.ref}`}>
            <JobFacts j={a} />
            <p>
              <span className={`ah-stage ${APP_TONE[a.status]}`} data-app-status={a.status}>
                {APP_LABEL[a.status]}
              </span>{" "}
              <span className="muted">applied {fmt(a.applied_at)}</span>
            </p>
            {a.note ? <p className="muted">Your note: {a.note}</p> : null}
            {a.decision_note ? <p className="job-why">{a.decision_note}</p> : null}
            <Earnings v={a.earnings} />
            {a.status === "applied" ? (
              <button
                type="button"
                className={btn("ghost sm")}
                data-jact="withdraw"
                onClick={() => attempt(() => withdrawApplication(a.application_id), "Application withdrawn", refresh)}
              >
                Withdraw
              </button>
            ) : null}
          </article>
        </li>
      ))}
    </ul>
  );
}

function MyJobsList({ list, loading }: { list?: MyJob[]; loading: boolean }) {
  const refresh = useRefresh();
  if (loading)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  if (!list?.length)
    return (
      <EmptyState
        title="No jobs yet"
        text="When an admin accepts your application, the job shows here with the client's notes, the chat and its buttons."
      />
    );
  return (
    <ul className="job-grid">
      {list.map((j) => (
        <li key={j.id}>
          <MyJobCard j={j} refresh={refresh} />
        </li>
      ))}
    </ul>
  );
}

/** Closed at first; its content loads when it is opened. */
function Fold({ title, kind, children }: { title: string; kind: string; children: React.ReactNode }) {
  const [open, setOpen] = useState(false);
  return (
    <details className="job-fold" data-job-fold={kind} onToggle={(e) => setOpen(e.currentTarget.open)}>
      <summary>{title}</summary>
      {open ? children : null}
    </details>
  );
}

function JobHistory({ id }: { id: string }) {
  const q = useQuery({ queryKey: jobKeys.history(id), queryFn: () => jobHistory(id), retry: false });
  if (q.isPending) return <p className="muted">Loading…</p>;
  if (q.isError) return <p className="err">{jobsFriendly(q.error)}</p>;
  return (
    <ul className="timeline">
      {q.data.length ? (
        q.data.map((e, i) => (
          <li key={i}>
            <span className="muted">{fmt(e.at)}</span> {e.text}
          </li>
        ))
      ) : (
        <li className="muted">Nothing yet.</li>
      )}
    </ul>
  );
}

const HOLD: Record<WorkHold, string> = { paused: "Paused", not_started: "Not started yet" };

export function MyJobCard({ j, refresh }: { j: MyJob; refresh: () => Promise<unknown> }) {
  const has = (a: string) => j.actions.includes(a as never);
  // the proof dialogs show the job reference; a booster never gets the order code (47)
  const o = { id: j.id, code: j.ref, status: j.status, assigned_name: null, total: 0 };
  const lines = j.lines ?? [];
  const hold = (state: WorkHold) => {
    const why = window.prompt(
      `Why is job ${j.ref} ${state === "paused" ? "paused" : "not started yet"}? An admin gets this message and contacts you and the client.`,
    );
    if (why === null) return;
    void attempt(() => setJobHold(j.id, state, why), "Saved. The admin was told.", refresh);
  };
  return (
    <article className="ah-panel job-card" data-myjob={j.ref} aria-label={`My job ${j.ref}`}>
      <div className="job-top">
        <h2>{j.game_name || "Custom request"}</h2>
        {j.hold ? (
          <span className="ah-stage is-wait" data-hold={j.hold.state}>
            {HOLD[j.hold.state]}
          </span>
        ) : (
          <StageBadge stage={j.stage} who="staff" />
        )}
      </div>
      <p>
        <span className="ah-px" title="Job reference">
          {j.ref}
        </span>
        {j.client ? (
          <>
            {" "}
            · Client: <b>{j.client}</b>
          </>
        ) : null}
      </p>
      <ul className="job-lines">
        {lines.map((l, i) => (
          <li key={i}>
            <b>{l.title || "Service"}</b> ×{l.qty ?? 1}
            {l.opts ? <small>{l.opts}</small> : null}
          </li>
        ))}
      </ul>
      {j.notes ? <p className="ord-notes">{j.notes}</p> : null}
      <Earnings v={j.earnings} />
      {j.payout ? (
        <p className="ok" data-job-paid>
          Paid to you{j.payout.amount != null ? <>: {money(+(+j.payout.amount).toFixed(2))}</> : null}
          {j.payout.at ? <span className="muted"> · {fmt(j.payout.at)}</span> : null}
        </p>
      ) : null}
      {j.hold ? (
        <p className="notice" role="status">
          You said this job is {j.hold.state === "paused" ? "paused" : "not started yet"} {ago(j.hold.at)}:{" "}
          {j.hold.reason}. An admin was told. Press Continue work when you are on it again.
        </p>
      ) : null}
      {j.release_request ? (
        <p className="notice" role="status">
          You asked to give this job back {ago(j.release_request.created_at)}. An admin will answer; keep the client
          updated meanwhile.
        </p>
      ) : null}
      <div className="ord-acts">
        {has("start_job") ? (
          <button
            type="button"
            className={btn("p1 sm")}
            data-jact="start"
            onClick={() => attempt(() => startJob(j.id), "Started. Good luck!", refresh)}
          >
            Start work
          </button>
        ) : null}
        {has("resume") ? (
          <button
            type="button"
            className={btn("p1 sm")}
            data-jact="resume"
            onClick={() => attempt(() => setJobHold(j.id, "in_progress"), "In progress again.", refresh)}
          >
            Continue work
          </button>
        ) : null}
        {has("send_proof") ? (
          <button
            type="button"
            className={btn("p1 sm")}
            data-jact="proof"
            onClick={async () => {
              if (await openSendProof(o)) await refresh();
            }}
          >
            {j.stage === "proof_review" ? "Add more proof" : "Send proof"}
          </button>
        ) : null}
        {has("set_hold") && j.hold?.state !== "paused" ? (
          <button type="button" className={btn("ghost sm")} data-jact="pause" onClick={() => hold("paused")}>
            Pause
          </button>
        ) : null}
        {has("set_hold") && j.hold?.state !== "not_started" ? (
          <button type="button" className={btn("ghost sm")} data-jact="not-started" onClick={() => hold("not_started")}>
            Not started yet
          </button>
        ) : null}
        {has("view_proof") ? (
          <button
            type="button"
            className={btn("ghost sm")}
            onClick={async () => {
              if (await openCloseout(o)) await refresh();
            }}
          >
            Proof &amp; payment
          </button>
        ) : null}
        {has("release_job") ? (
          <button
            type="button"
            className={btn("ghost sm")}
            data-jact="release"
            onClick={() =>
              confirm(`Give job ${j.ref} back? It goes back on the job board.`) &&
              attempt(() => releaseJob(j.id), "Job released", refresh)
            }
          >
            Release job
          </button>
        ) : null}
        {has("request_release") ? (
          <button
            type="button"
            className={btn("ghost sm")}
            data-jact="request-release"
            onClick={() => {
              const why = window.prompt("Why do you need to give this job back? An admin reads this before deciding.");
              if (why === null) return;
              void attempt(() => requestRelease(j.id, why), "Request sent. An admin will answer soon.", refresh);
            }}
          >
            Ask to release
          </button>
        ) : null}
      </div>
      {j.chat ? (
        <>
          {j.status === "in_progress" ? <VaultStaff orderId={j.id} /> : null}
          <Fold title="Chat with the client" kind="chat">
            <OrderChat job={j.id} />
          </Fold>
        </>
      ) : null}
      {j.chat !== undefined ? (
        <Fold title="History" kind="history">
          <JobHistory id={j.id} />
        </Fold>
      ) : null}
    </article>
  );
}
