"use client";
import { jobKeys } from "@/features/orders/api";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import {
  acceptApplication,
  approveRelease,
  declineApplication,
  jobsFriendly,
  orderApplicants,
  rejectRelease,
  type Applicant,
  type BoosterCard,
  type ReleaseRequest,
} from "@/lib/supabase/rpc/jobs";
import { fmt } from "@/features/orders/types";

// Admin (Orders permission), in the order details: who applied for this job (27_job_board.sql) and any request from the
// booster to give a started job back. Accept assigns the booster and declines the others, all in the database.

const Who = ({ c }: { c: BoosterCard }) => (
  <p className="row l">
    <b>{c.name}</b>
    {c.rank ? <span className="muted">· {c.rank}</span> : null}
    {c.suspended ? <span className="ah-stage is-alert">Suspended</span> : null}
    <span className="muted">
      · {c.active_jobs}/{c.max_jobs} active jobs · {c.completed_jobs} completed
    </span>
    {c.games.length ? (
      <span className="muted">· plays {c.games.join(", ")}</span>
    ) : (
      <span className="muted">· no games set</span>
    )}
  </p>
);

const ask = (q: string) => {
  const v = window.prompt(q);
  return v === null ? null : v.trim();
};

export function Applicants({
  orderId,
  canAccept,
  canRelease,
  onChanged,
}: {
  orderId: string;
  /** the database listed accept_application / decline_application for this order */
  canAccept: boolean;
  /** the database listed approve_release / reject_release for this order */
  canRelease: boolean;
  /** called after a change (the dialog closes and the list reloads) */
  onChanged: () => void | Promise<void>;
}) {
  // always fresh: the dialog is opened again after changes, and a cached list would show old applicants
  const q = useQuery({
    queryKey: jobKeys.applicants(orderId),
    queryFn: () => orderApplicants(orderId),
    retry: false,
    gcTime: 0,
    refetchOnMount: "always",
  });
  const [busy, setBusy] = useState(false);
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    try {
      await fn();
      toast(ok);
      await onChanged();
    } catch (e) {
      toast(jobsFriendly(e), true);
      await q.refetch();
    } finally {
      setBusy(false);
    }
  };
  if (q.error)
    return (
      <p className="err" role="alert">
        {jobsFriendly(q.error)}
      </p>
    );
  if (!q.data) return null;
  const active = q.data.applications.filter((a) => a.status === "applied");
  const past = q.data.applications.filter((a) => a.status !== "applied");
  const pending = q.data.release_requests.filter((r) => r.status === "pending");
  if (!q.data.applications.length && !q.data.release_requests.length) return null;
  return (
    <section className="applicants-box" aria-label="Applicants">
      {pending.length ? (
        <>
          <b>Release request</b>
          <ul className="applicants">
            {pending.map((r: ReleaseRequest) => (
              <li key={r.id} className="applicant" data-release={r.id}>
                <Who c={r} />
                <p>
                  Asked {fmt(r.created_at)} to give this job back{r.reason ? <>: “{r.reason}”</> : "."}
                </p>
                {canRelease ? (
                  <div className="row l">
                    <button
                      type="button"
                      className={btn("p1 sm")}
                      disabled={busy}
                      data-rel="approve"
                      onClick={() =>
                        confirm(`Take ${r.name} off this job? The order goes back on the job board.`) &&
                        run(
                          () => approveRelease(r.id, ask("A note for the order history (optional)") || null),
                          "Released: the job is open again",
                        )
                      }
                    >
                      Approve release
                    </button>
                    <button
                      type="button"
                      className={btn("ghost sm")}
                      disabled={busy}
                      data-rel="reject"
                      onClick={() => {
                        const why = ask(`Why does ${r.name} keep the job? (they see this)`);
                        if (why !== null)
                          void run(
                            () => rejectRelease(r.id, why || null),
                            "Request rejected: the booster keeps the job",
                          );
                      }}
                    >
                      Reject
                    </button>
                  </div>
                ) : null}
              </li>
            ))}
          </ul>
        </>
      ) : null}
      <b>Applicants{active.length ? ` (${active.length})` : ""}</b>
      {active.length ? (
        <ul className="applicants">
          {active.map((a: Applicant) => (
            <li key={a.id} className="applicant" data-applicant={a.id}>
              <Who c={a} />
              <p className="muted">
                Applied {fmt(a.created_at)}
                {a.note ? <> · “{a.note}”</> : null}
              </p>
              {canAccept ? (
                <div className="row l">
                  <button
                    type="button"
                    className={btn("p1 sm")}
                    disabled={busy}
                    data-app="accept"
                    onClick={() =>
                      run(() => acceptApplication(a.id), `${a.name} has the job. The other applicants were told.`)
                    }
                  >
                    Accept {a.name}
                  </button>
                  <button
                    type="button"
                    className={btn("ghost sm")}
                    disabled={busy}
                    data-app="decline"
                    onClick={() => {
                      const why = ask(`Why is ${a.name} not picked? (optional, they see this)`);
                      if (why !== null) void run(() => declineApplication(a.id, why || null), "Declined");
                    }}
                  >
                    Decline
                  </button>
                </div>
              ) : null}
            </li>
          ))}
        </ul>
      ) : (
        <p className="muted">Nobody is waiting for an answer.</p>
      )}
      {past.length ? (
        <details>
          <summary>Earlier applications ({past.length})</summary>
          <ul className="applicants">
            {past.map((a) => (
              <li key={a.id} className="applicant">
                <Who c={a} />
                <p className="muted">
                  {a.status} {a.decided_at ? fmt(a.decided_at) : ""}
                  {a.decision_note ? <> · {a.decision_note}</> : null}
                </p>
              </li>
            ))}
          </ul>
        </details>
      ) : null}
    </section>
  );
}
