"use client";
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import {
  jobBoostersAdmin,
  jobSettingsGet,
  jobFirstAccessSave,
  jobProtectionSave,
  jobSettingsSave,
  jobsFriendly,
  setBoosterMaxJobs,
  type AssignmentMode,
  type BoosterCard,
} from "@/lib/supabase/rpc/jobs";
import { fmt } from "@/features/orders/types";

// Members → Jobs (27_job_board.sql): how open jobs reach a booster (decision D8) and how many jobs a booster may hold.
// Saving needs the Settings permission; a booster's own limit needs Settings or Teams. The database checks both.

export function JobSettings({ canLimits }: { canLimits: boolean }) {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["job-settings"], queryFn: jobSettingsGet, retry: false });
  const boosters = useQuery({ queryKey: ["job-boosters"], queryFn: jobBoostersAdmin, retry: false });
  const [busy, setBusy] = useState(false);
  if (q.error)
    return (
      <p className="err" role="alert">
        {jobsFriendly(q.error)}
      </p>
    );
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const s = q.data;
  const noGames = (boosters.data ?? []).filter((b) => !b.games.length);
  return (
    <>
      <form
        className="card stack-f job-settings"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = new FormData(e.currentTarget);
          setBusy(true);
          try {
            let r = await jobSettingsSave(String(f.get("mode")) as AssignmentMode, Number(f.get("max")));
            // 29: the buyer protection period (only shown once 29 is run)
            if (f.has("protection") && Number(f.get("protection")) !== r.protection_days)
              r = await jobProtectionSave(Number(f.get("protection")));
            if (f.has("first") && Number(f.get("first")) !== r.first_access_minutes)
              r = await jobFirstAccessSave(Number(f.get("first")));
            qc.setQueryData(["job-settings"], r);
            toast("Saved");
          } catch (er) {
            toast(jobsFriendly(er), true);
          } finally {
            setBusy(false);
          }
        }}
      >
        <fieldset disabled={!s.can_edit || busy}>
          <legend>How a booster gets an open job</legend>
          <label className="row l">
            <input type="radio" name="mode" value="apply" defaultChecked={s.assignment_mode === "apply"} />
            <span>
              <b>By rank</b> (recommended). Pro boosters apply and an admin with the Orders permission picks one. Elite and
              Legendary boosters take a paid job at once.
            </span>
          </label>
          <label className="row l">
            <input type="radio" name="mode" value="first_come" defaultChecked={s.assignment_mode === "first_come"} />
            <span>
              <b>First come, first served for everybody.</b> The first booster who takes the job gets it at once (they still need the
              game on their profile and room under their job limit).
            </span>
          </label>
        </fieldset>
        <label>
          Most active jobs per booster
          <input
            name="max"
            type="number"
            min={1}
            max={50}
            defaultValue={s.max_active_jobs}
            required
            disabled={!s.can_edit || busy}
          />
        </label>
        <p className="muted">
          Active = assigned, in progress, proof waiting or proof sent back. You can give one booster a different number
          below.
        </p>
        {s.first_access_minutes != null ? (
          <>
            <label>
              Legendary first access (minutes)
              <input
                name="first"
                type="number"
                min={0}
                max={120}
                defaultValue={s.first_access_minutes}
                required
                disabled={!s.can_edit || busy}
                aria-describedby="js-first-help"
              />
            </label>
            <p className="muted" id="js-first-help">
              Legendary boosters see a new paid job this many minutes before everybody else. If no Legendary booster can take it, it
              opens for everybody at once. 0 switches this off.
            </p>
          </>
        ) : null}
        {s.protection_days != null ? (
          <>
            <label>
              Buyer protection period (days)
              <input
                name="protection"
                type="number"
                min={1}
                max={30}
                defaultValue={s.protection_days}
                required
                disabled={!s.can_edit || busy}
                aria-describedby="js-protection-help"
              />
            </label>
            <p className="muted" id="js-protection-help">
              After you check the proof, the client has this many days to confirm or report a problem. With no report,
              the order confirms itself. The booster can be paid only after that, and never while a problem report is
              open.
            </p>
          </>
        ) : null}
        <div className="row l">
          {s.can_edit ? (
            <button className={btn("primary sm")} disabled={busy}>
              Save
            </button>
          ) : (
            <span className="muted">Changing this needs the Settings permission.</span>
          )}
          {s.updated_at ? <small className="muted">Last changed {fmt(s.updated_at)}</small> : null}
        </div>
      </form>
      <h2 className="h3">Boosters</h2>
      {boosters.error ? <p className="err">{jobsFriendly(boosters.error)}</p> : null}
      {noGames.length ? (
        <p className="notice" role="status">
          {noGames.length === 1 ? "1 booster has" : `${noGames.length} boosters have`} no games on their profile, so
          they see no jobs: {noGames.map((b) => b.name).join(", ")}. Ask them to fill in{" "}
          <Link href={routes.myProfile()} className="link-btn">
            My public profile
          </Link>
          .
        </p>
      ) : null}
      {boosters.data?.length ? (
        <div className="tbl-wrap">
          <table className="tbl">
            <caption className="sr-only">Boosters of the main team</caption>
            <thead>
              <tr>
                <th scope="col">Booster</th>
                <th scope="col">Games</th>
                <th scope="col">Active</th>
                <th scope="col">Completed</th>
                <th scope="col">Own limit</th>
              </tr>
            </thead>
            <tbody>
              {boosters.data.map((b) => (
                <BoosterRow key={b.user_id} b={b} canLimits={canLimits} />
              ))}
            </tbody>
          </table>
        </div>
      ) : boosters.data ? (
        <p className="muted">No boosters in the main team yet.</p>
      ) : null}
    </>
  );
}

function BoosterRow({ b, canLimits }: { b: BoosterCard; canLimits: boolean }) {
  const qc = useQueryClient();
  const [v, setV] = useState(b.max_override == null ? "" : String(b.max_override));
  return (
    <tr data-booster={b.user_id}>
      <td>
        {b.name}
        {b.suspended ? <span className="ah-stage is-alert"> Suspended</span> : null}
      </td>
      <td>{b.games.length ? b.games.join(", ") : <span className="muted">none</span>}</td>
      <td>
        {b.active_jobs}/{b.max_jobs}
      </td>
      <td>{b.completed_jobs}</td>
      <td>
        {canLimits ? (
          <form
            className="row l"
            onSubmit={async (e) => {
              e.preventDefault();
              try {
                await setBoosterMaxJobs(b.user_id, v.trim() === "" ? null : Number(v));
                toast("Saved");
                await qc.refetchQueries({ queryKey: ["job-boosters"] });
              } catch (er) {
                toast(jobsFriendly(er), true);
              }
            }}
          >
            <input
              type="number"
              min={0}
              max={50}
              value={v}
              placeholder="default"
              aria-label={`Own job limit for ${b.name} (empty = the default)`}
              onChange={(e) => setV(e.target.value)}
              style={{ inlineSize: "7em" }}
            />
            <button className={btn("ghost sm")}>Save</button>
          </form>
        ) : (
          (b.max_override ?? "default")
        )}
      </td>
    </tr>
  );
}
