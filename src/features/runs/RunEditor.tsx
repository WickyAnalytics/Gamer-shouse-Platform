"use client";
import { useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { openDialog } from "@/features/admin/dialog-host";
import { gamesOf, servicesOf } from "@/features/catalog/lib/catalog";
import type { Catalog } from "@/features/catalog/types";
import { localZone, utcToZoned, zonedToUtc, ZONES, type Run } from "./lib/runs";

// The run editor (legacy product.openRunEditor). Resolves with { p, weeks } to save, { del: id } to delete, or null.
// Seats and prices are checked again by save_run in the database.
export type RunEdit = { p: Record<string, unknown>; weeks: number } | { del: string };
type Team = { id: string; name: string };

function RunForm({
  st,
  run,
  game0,
  teams,
  done,
}: {
  st: Pick<Catalog, "items">;
  run: Run | null;
  game0: string;
  teams: Team[];
  done: (v: RunEdit | null) => void;
}) {
  const tz = run?.timezone || localZone(),
    games = gamesOf(st, { admin: true });
  const zones = [...new Set([tz, localZone(), ...ZONES])];
  const [game, setGame] = useState(run?.game || game0 || games[0]?.data.slug || "");
  const [flex, setFlex] = useState(!!run && !run.starts_at);
  const err = useRef<HTMLParagraphElement>(null);
  const say = (t: string) => {
    if (err.current) err.current.textContent = t;
  };
  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget,
      v = Object.fromEntries(new FormData(f)) as Record<string, string>;
    if (!v.title?.trim()) return say("Give the run a title.");
    if (!/^\d+(\.\d{1,2})?$/.test((v.price ?? "").trim()))
      return say("Enter the price per seat, for example 25 or 24.99.");
    const start = flex ? null : zonedToUtc(v.start ?? "", v.timezone ?? tz);
    if (!flex && !start) return say("Pick a start date and time, or tick Flex start.");
    done({
      weeks: +(v.weeks || 1),
      p: {
        ...(run ? { id: run.id } : {}),
        team_id: v.team_id,
        game: v.game,
        service_id: v.service_id || null,
        title: v.title.trim(),
        run_type: v.run_type,
        difficulty: v.difficulty,
        region: v.region,
        starts_at: start,
        timezone: v.timezone,
        flex_note: flex ? v.flex_note : "",
        seats_total: String(v.seats_total),
        price: (v.price ?? "").trim(),
        sale_price: (v.sale_price || "").trim(),
        visible: (f.elements.namedItem("visible") as HTMLInputElement).checked,
        notes: v.notes,
        ...(run ? { status: v.status } : {}),
      },
    });
  };
  const s = (x: unknown) => (x == null ? "" : String(x));
  return (
    <form className="dlg-form editor" noValidate onSubmit={submit}>
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>{run ? "Edit run" : "New run"}</h3>
        </ModalTitle>
        <button type="button" className="x" data-cancel aria-label="Close" onClick={() => done(null)}>
          ×
        </button>
      </div>
      <div className="ed-body">
        <div className="two">
          <label>
            Game
            <select name="game" required value={game} onChange={(e) => setGame(e.target.value)}>
              {games.map((g) => (
                <option key={g.id} value={g.data.slug}>
                  {g.data.name}
                </option>
              ))}
            </select>
          </label>
          <label>
            Team
            <select name="team_id" defaultValue={run?.team_id || teams[0]?.id}>
              {teams.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.name}
                </option>
              ))}
            </select>
          </label>
        </div>
        <label>
          Title
          <input
            name="title"
            required
            maxLength={120}
            defaultValue={run?.title || ""}
            placeholder="e.g. Heroic full clear"
          />
        </label>
        <label>
          Linked service (optional, shows the run on that service page)
          <select name="service_id" key={game} defaultValue={run?.service_id ?? ""}>
            <option value="">No linked service</option>
            {servicesOf(st, game, true).map((x) => (
              <option key={x.id} value={x.id}>
                {x.data.title}
              </option>
            ))}
          </select>
        </label>
        <div className="three">
          <label>
            Run type
            <input name="run_type" maxLength={60} defaultValue={run?.run_type || ""} placeholder="Full clear" />
          </label>
          <label>
            Difficulty
            <input
              name="difficulty"
              maxLength={30}
              defaultValue={run?.difficulty || ""}
              placeholder="Heroic"
              list="run-diffs"
            />
          </label>
          <label>
            Region
            <input name="region" maxLength={20} defaultValue={run?.region || ""} placeholder="EU" list="run-regions" />
          </label>
        </div>
        <datalist id="run-diffs">
          <option>Normal</option>
          <option>Heroic</option>
          <option>Mythic</option>
        </datalist>
        <datalist id="run-regions">
          <option>EU</option>
          <option>US</option>
        </datalist>
        <label className="chk">
          <input type="checkbox" name="flex" checked={flex} onChange={(e) => setFlex(e.target.checked)} /> Flex start
          (no fixed time; starts when the group is ready)
        </label>
        <div className="two" data-when hidden={flex}>
          <label>
            Start (in the time zone on the right)
            <input type="datetime-local" name="start" defaultValue={utcToZoned(run?.starts_at, tz)} />
          </label>
          <label>
            Time zone
            <select name="timezone" defaultValue={tz}>
              {zones.map((z) => (
                <option key={z}>{z}</option>
              ))}
            </select>
          </label>
        </div>
        <label data-flex hidden={!flex}>
          Flex note
          <input
            name="flex_note"
            maxLength={120}
            defaultValue={run?.flex_note || ""}
            placeholder="e.g. Starts as soon as 20 seats are booked"
          />
        </label>
        <div className="three">
          <label>
            Seats
            <input
              name="seats_total"
              type="number"
              min={1}
              max={100}
              required
              defaultValue={s(run?.seats_total ?? 20)}
            />
          </label>
          <label>
            Price per seat ($)
            <input name="price" inputMode="decimal" required defaultValue={s(run?.price)} />
          </label>
          <label>
            Sale price ($, optional)
            <input name="sale_price" inputMode="decimal" defaultValue={s(run?.sale_price)} />
          </label>
        </div>
        <label>
          Notes for clients (optional)
          <input name="notes" maxLength={500} defaultValue={s(run?.notes)} />
        </label>
        <div className="two">
          {run ? (
            <label>
              Status
              <select name="status" defaultValue={run.status === "full" ? "scheduled" : s(run.status)}>
                {["scheduled", "started", "done", "cancelled"].map((v) => (
                  <option key={v}>{v}</option>
                ))}
              </select>
            </label>
          ) : (
            <label>
              Repeat every week
              <select name="weeks" defaultValue="1">
                {[1, 2, 3, 4, 6, 8, 12].map((n) => (
                  <option key={n} value={n}>
                    {n === 1 ? "No, just once" : `${n} weeks`}
                  </option>
                ))}
              </select>
            </label>
          )}
          <label className="chk">
            <input type="checkbox" name="visible" defaultChecked={run?.visible !== false} /> Show to clients
          </label>
        </div>
        {run ? (
          <p className="muted">
            {run.seats_taken || 0} seat(s) booked. Seats only change through orders; a cancelled order gives its seats
            back.
          </p>
        ) : (
          <p className="muted">A new visible run is posted to the team’s Discord channel.</p>
        )}
      </div>
      <p className="err" id="ed-err" role="alert" ref={err} />
      <div className="row">
        {run ? (
          <button
            type="button"
            className={btn("ghost") + " danger-b"}
            data-run-del
            onClick={() => {
              if (confirm("Delete this run? A run with bookings can only be cancelled.")) done({ del: run.id });
            }}
          >
            Delete
          </button>
        ) : null}
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Save run
        </button>
      </div>
    </form>
  );
}

export const openRunEditor = (st: Pick<Catalog, "items">, run: Run | null, o: { game: string; teams: Team[] }) =>
  openDialog<RunEdit>(run ? "Edit run" : "New run", (done) => (
    <RunForm st={st} run={run} game0={o.game} teams={o.teams} done={done} />
  ));
