"use client";
import { useMemo, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";
import * as H from "@/lib/supabase/rpc/hub";
import {
  calc,
  day,
  fmt,
  num,
  rowsFromSheet,
  rstate,
  ruleDefaults,
  usd,
  type Balance,
  type ImportRow,
  type LedgerRow,
} from "./lib";

const Head = ({ title, sub, done }: { title: string; sub?: string; done: () => void }) => (
  <div className="ed-head">
    <div>
      <ModalTitle asChild>
        <h3>{title}</h3>
      </ModalTitle>
      {sub ? <small className="muted">{sub}</small> : null}
    </div>
    <button type="button" className="x" data-cancel aria-label="Close" onClick={done}>
      ×
    </button>
  </div>
);

/** Runs an RPC; on error the message is shown in `err`, on success `okMsg` is toasted. */
async function attempt(fn: () => Promise<unknown>, okMsg: string | null, err?: (m: string) => void) {
  try {
    await fn();
    if (okMsg) toast(okMsg);
    return true;
  } catch (e) {
    (err ?? ((m: string) => toast(m, true)))((e as Error).message);
    return false;
  }
}

// ── split ──
type Row = { booster_id: string; name: string; done: number | string; manual: number | string };
export function openSplit(r: LedgerRow, bal: Balance[], adm: boolean) {
  return openDialog<boolean>(`Split ${r.code}`, (done) => <SplitView r={r} bal={bal} adm={adm} done={done} />, "wide");
}
function SplitView({ r, bal, adm, done }: { r: LedgerRow; bal: Balance[]; adm: boolean; done: (v: boolean | null) => void }) {
  const locked = !!r.locked,
    paid = rstate(r) === "paid",
    ro = !adm || locked || paid,
    prices = r.total != null; // 48: a team leader gets no price, so the shares are shown as the database sent them
  const [o, setO] = useState(() => {
    const d = ruleDefaults(r),
      fresh = !r.shares.length && !r.locked && !r.imported;
    return {
      runs: r.runs,
      seats: (fresh && d.seats) || r.seats || 0,
      house_percent: r.house_percent ?? null,
      split_mode: (fresh && d.mode) || r.split_mode || "seats",
      leftover_mode: (fresh && d.leftover) || r.leftover_mode || "finishers",
      run_type: r.run_type || "",
      source: r.source || "",
    } as {
      runs: number;
      seats: number;
      house_percent: number | null;
      split_mode: string;
      leftover_mode: string;
      run_type: string;
      source: string;
    };
  });
  const [rows, setRows] = useState<Row[]>(() =>
    r.shares.map((s) => ({ booster_id: s.booster_id, name: s.name, done: s.done, manual: s.manual ?? "" })),
  );
  const [err, setErr] = useState("");
  const mode = useRef<"draft" | "final">("draft");
  const free = bal.filter((b) => (b.active || rows.some((x) => x.booster_id === b.id)) && !rows.some((x) => x.booster_id === b.id));
  const res = useMemo(() => {
    const c = calc({ ...o, total: r.total, house: r.house }, rows);
    return prices ? c : { ...c, rows: c.rows.map((x) => ({ ...x, share: r.shares.find((s) => s.booster_id === x.booster_id)?.share ?? 0 })) };
  }, [o, rows, r, prices]);
  const set = <K extends keyof typeof o>(k: K, v: (typeof o)[K]) => setO((p) => ({ ...p, [k]: v }));
  const setRow = (i: number, k: "done" | "manual", v: string) =>
    setRows((p) => p.map((x, j) => (j === i ? { ...x, [k]: v } : x)));
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErr("");
    if (o.split_mode === "manual" && rows.some((x) => x.manual === "")) return setErr("Type an amount for every booster.");
    const fin = mode.current === "final";
    if (fin && !rows.length) return setErr("Add at least one booster first.");
    const ok = await attempt(
      async () => {
        await H.setSplit(r.id, {
          runs: o.runs,
          seats: o.seats,
          mode: o.split_mode,
          leftover: o.leftover_mode,
          house: o.house_percent,
          run_type: o.run_type,
          source: o.source,
        });
        await H.saveShares(
          r.id,
          rows.map((x) => ({ booster_id: x.booster_id, done: +x.done || 0, manual: x.manual === "" ? "" : String(x.manual) })),
        );
        if (fin) await H.lockSplit(r.id, true);
      },
      fin ? "Finalized. It is ready to pay." : "Saved",
      setErr,
    );
    if (ok) done(true);
  };
  return (
    <form className="dlg-form editor" id="sp-form" onSubmit={submit}>
      <Head
        title={`Split · ${r.code}`}
        sub={`${r.service || r.game_name || ""}${prices ? ` · ${usd(r.total)}` : ""}${prices && r.currency !== "USD" && r.currency ? ` (${fmt(r.orig_price)} ${r.currency})` : ""}`}
        done={() => done(null)}
      />
      <div className="ed-body">
        {r.hold && !paid ? (
          <p className="muted" data-hold>
            <b>{locked ? "Not payable yet:" : "Can’t be finalized yet:"}</b> {r.hold}
          </p>
        ) : null}
        <div className="three">
          <label>
            Runs ordered
            <input name="runs" type="number" min="0.25" step="any" value={o.runs} disabled={ro} onChange={(e) => set("runs", +e.target.value || 1)} />
          </label>
          <label>
            Seats <small>0 = people who worked</small>
            <input name="seats" type="number" min="0" step="1" value={o.seats} disabled={ro} onChange={(e) => set("seats", +e.target.value || 0)} />
          </label>
          {prices ? (
          <label>
            House % <small>blank = team default</small>
            <input
              name="house_percent"
              type="number"
              min="0"
              max="100"
              step="any"
              value={o.house_percent ?? ""}
              disabled={ro}
              onChange={(e) => set("house_percent", e.target.value === "" ? null : +e.target.value)}
            />
          </label>
          ) : null}
        </div>
        <div className="two">
          <label>
            How to split
            <select name="split_mode" value={o.split_mode} disabled={ro} onChange={(e) => set("split_mode", e.target.value)}>
              <option value="seats">Equal seats × runs done (MMO runs)</option>
              <option value="units">By work done (hours, levels…)</option>
              <option value="manual">I type each amount</option>
            </select>
          </label>
          <label>
            Unfinished runs{" "}
            <select name="leftover_mode" value={o.leftover_mode} disabled={ro || o.split_mode !== "seats"} onChange={(e) => set("leftover_mode", e.target.value)}>
              <option value="finishers">Shared by who did 100%</option>
              <option value="pro_rata">Shared by work done</option>
              <option value="house">Team keeps it</option>
            </select>
          </label>
        </div>
        <div className="two">
          <label>
            Run type
            <input name="run_type" value={o.run_type} placeholder="Pilot or Selfplay" disabled={ro} onChange={(e) => set("run_type", e.target.value)} />
          </label>
          <label>
            Boost from
            <input name="source" value={o.source} placeholder="who brought the order" disabled={ro} onChange={(e) => set("source", e.target.value)} />
          </label>
        </div>
        <div className="sp-rows">
          <div className="sp-h">
            <span>Booster</span>
            <span>Runs done</span>
            {o.split_mode === "manual" ? <span>Amount $</span> : null}
            <span className="r">Gets</span>
            <span />
          </div>
          {rows.length ? (
            rows.map((x, i) => (
              <div className="sp-r" key={x.booster_id} data-i={i}>
                <span>{x.name}</span>
                <input data-f="done" type="number" min="0" step="any" value={x.done} disabled={ro} aria-label={`Runs done by ${x.name}`} onChange={(e) => setRow(i, "done", e.target.value)} />
                {o.split_mode === "manual" ? (
                  <input data-f="manual" type="number" min="0" step="any" value={x.manual} disabled={ro} aria-label={`Amount for ${x.name}`} onChange={(e) => setRow(i, "manual", e.target.value)} />
                ) : null}
                <b className="r" data-share>
                  {usd(res.rows[i]?.share || 0)}
                </b>
                {ro ? <span /> : (
                  <button type="button" className="x sm" data-rm aria-label={`Remove ${x.name}`} onClick={() => setRows((p) => p.filter((_, j) => j !== i))}>
                    ×
                  </button>
                )}
              </div>
            ))
          ) : (
            <p className="muted">Nobody yet. Add the boosters who worked on this order.</p>
          )}
        </div>
        {ro ? null : (
          <div className="sp-add">
            <select
              id="sp-pick"
              value=""
              aria-label="Add a booster"
              onChange={(e) => {
                const b = bal.find((x) => x.id === e.target.value);
                if (b) setRows((p) => [...p, { booster_id: b.id, name: b.name, done: o.runs, manual: "" }]);
              }}
            >
              <option value="">Add a booster…</option>
              {free.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.name}
                </option>
              ))}
            </select>
            <button
              type="button"
              className={btn("ghost sm")}
              data-all
              onClick={() =>
                setRows((p) => [
                  ...p,
                  ...bal.filter((b) => b.active && !p.some((x) => x.booster_id === b.id)).map((b) => ({ booster_id: b.id, name: b.name, done: o.runs, manual: "" })),
                ])
              }
            >
              Add everyone, full runs
            </button>
          </div>
        )}
        {prices ? (
        <div className="sp-sum" id="sp-sum">
          <span>
            Pool <b>{usd(res.pool)}</b>
            {res.pool < (r.total ?? 0) - 0.004 ? <small className="muted"> after {num(o.house_percent ?? r.house)}% house</small> : null}
          </span>
          <span>
            To boosters <b>{usd(res.paid)}</b>
          </span>
          <span>{res.kept > 0.004 ? <>Team keeps <b>{usd(res.kept)}</b></> : "Fully shared"}</span>
        </div>
        ) : null}
        <p className="err" id="sp-err" role="alert">
          {err}
        </p>
      </div>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Close
        </button>
        {adm && locked && !paid ? (
          <button
            type="button"
            className={btn("ghost")}
            data-reopen
            onClick={async () => {
              if (await attempt(() => H.lockSplit(r.id, false), "Re-opened")) done(true);
            }}
          >
            Re-open
          </button>
        ) : null}
        {!ro ? (
          <>
            <button type="submit" className={btn("ghost")} data-save="draft" onClick={() => (mode.current = "draft")}>
              Save draft
            </button>
            <button type="submit" className={btn("primary")} data-save="final" onClick={() => (mode.current = "final")}>
              Save and finalize
            </button>
          </>
        ) : null}
      </div>
    </form>
  );
}

// ── join ("I worked on this") ──
export function openJoin(r: LedgerRow) {
  return openDialog<boolean>(`Join ${r.code}`, (done) => <JoinView r={r} done={done} />);
}
function JoinView({ r, done }: { r: LedgerRow; done: (v: boolean | null) => void }) {
  const [err, setErr] = useState("");
  return (
    <form
      className="dlg-form"
      id="jn-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const v = +(e.currentTarget.elements.namedItem("done") as HTMLInputElement).value;
        if (await attempt(() => H.joinOrder(r.id, v), "Added to the order", setErr)) done(true);
      }}
    >
      <ModalTitle asChild>
        <h3>{r.code}</h3>
      </ModalTitle>
      <p className="muted">{r.service || ""}. Tell the owner how much of this order you did. They review it before it is paid.</p>
      <label>
        Runs you did (of {num(r.runs)})
        <input name="done" type="number" min="0" step="any" defaultValue={r.runs} required />
      </label>
      <p className="err" id="jn-err" role="alert">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Save
        </button>
      </div>
    </form>
  );
}

// ── add / edit booster ──
export function openBoosterForm(team: string, b: Balance | null) {
  return openDialog<boolean>(b ? "Edit booster" : "Add booster", (done) => <BoosterView team={team} b={b} done={done} />);
}
function BoosterView({ team, b, done }: { team: string; b: Balance | null; done: (v: boolean | null) => void }) {
  const [err, setErr] = useState("");
  return (
    <form
      className="dlg-form"
      id="bs-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
        if (
          await attempt(
            () => H.saveBooster(team, { id: b?.id, name: f.name!.value, email: f.email!.value, method: f.method!.value, active: f.active!.checked }),
            "Saved",
            setErr,
          )
        )
          done(true);
      }}
    >
      <ModalTitle asChild>
        <h3>{b ? "Edit booster" : "Add booster"}</h3>
      </ModalTitle>
      <label>
        Name
        <input name="name" required maxLength={60} defaultValue={b?.name || ""} />
      </label>
      <label>
        Email (optional) <small>If they sign up with this email they get booster access to this team</small>
        <input name="email" type="email" defaultValue={b?.email || ""} />
      </label>
      <label>
        How they get paid (private)
        <input name="method" maxLength={120} defaultValue={b?.payout_method || ""} placeholder="e.g. InstaPay, Vodafone Cash 010…" />
      </label>
      <label className="chk">
        <input name="active" type="checkbox" defaultChecked={b?.active !== false} /> Active (shows up when splitting orders)
      </label>
      <p className="err" id="bs-err" role="alert">
        {err}
      </p>
      <div className="row">
        {b ? (
          <button
            type="button"
            className={btn("ghost") + " danger-b"}
            data-del
            onClick={async () => {
              if (!confirm(`Delete ${b.name}? Only possible if they have no work on record.`)) return;
              if (await attempt(() => H.deleteBooster(b.id), "Deleted", () => setErr("This booster has work on record. Mark them inactive instead."))) done(true);
            }}
          >
            Delete
          </button>
        ) : null}
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Save
        </button>
      </div>
    </form>
  );
}

// ── assign selected orders ──
export function openAssign(ids: string[], bal: Balance[]) {
  return openDialog<boolean>("Assign orders", (done) => <AssignView ids={ids} bal={bal} done={done} />);
}
function AssignView({ ids, bal, done }: { ids: string[]; bal: Balance[]; done: (v: boolean | null) => void }) {
  const [err, setErr] = useState("");
  const act = bal.filter((b) => b.active);
  return (
    <form
      className="dlg-form"
      id="as-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const bs = [...e.currentTarget.querySelectorAll<HTMLInputElement>("[name=b]:checked")].map((x) => x.value);
        if (!bs.length) return setErr("Pick at least one booster.");
        if (await attempt(() => H.bulkAssign(ids, bs), "Assigned. Review the split, then finalize.", setErr)) done(true);
      }}
    >
      <ModalTitle asChild>
        <h3>
          Assign {ids.length} {ids.length === 1 ? "order" : "orders"}
        </h3>
      </ModalTitle>
      <p className="muted">
        Pick everyone who did <b>all the runs</b> on these orders. You can still fine-tune each order afterwards.
      </p>
      <div className="as-list">
        {act.length ? (
          act.map((b) => (
            <label className="chk" key={b.id}>
              <input type="checkbox" name="b" value={b.id} /> {b.name}
            </label>
          ))
        ) : (
          <p className="muted">Add boosters first.</p>
        )}
      </div>
      <p className="err" id="as-err" role="alert">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Assign
        </button>
      </div>
    </form>
  );
}

// ── import history ──
export function openImport(team: string, games: { slug: string; name: string }[]) {
  return openDialog<boolean>("Import history", (done) => <ImportView team={team} games={games} done={done} />, "wide");
}
function ImportView({ team, games, done }: { team: string; games: { slug: string; name: string }[]; done: (v: boolean | null) => void }) {
  const [rows, setRows] = useState<ImportRow[]>([]);
  const [game, setGame] = useState(games[0]?.slug ?? "");
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const fromText = (txt: string) => {
    const r = rowsFromSheet(txt);
    setRows(r);
    setErr(r.length ? "" : "I could not find order rows. Copy the header row too.");
  };
  // The history file is never shipped with the site: the admin uploads it here (CSV from the sheet, or a JSON export).
  const onFile = async (f: File | undefined) => {
    if (!f) return;
    const txt = await f.text();
    if (/\.json$/i.test(f.name) || /^\s*\[/.test(txt)) {
      try {
        const j = JSON.parse(txt) as unknown;
        const r = Array.isArray(j)
          ? (j as ImportRow[]).filter((x) => x && x.date && +x.price > 0).map((x) => ({ ...x, shares: Array.isArray(x.shares) ? x.shares : [] }))
          : [];
        setRows(r);
        setErr(r.length ? "" : "That JSON file has no order rows.");
      } catch {
        setRows([]);
        setErr("That file is not valid JSON.");
      }
    } else fromText(txt);
  };
  const total = rows.reduce((a, r) => a + r.price * r.rate, 0);
  return (
    <form
      className="dlg-form editor"
      id="im-form"
      onSubmit={async (e) => {
        e.preventDefault();
        setBusy(true);
        const ok = await attempt(
          async () => {
            const res = (await H.importLedger(team, game, rows as never)) as { imported?: number; skipped?: number } | null;
            toast(`Imported ${res?.imported ?? 0} orders${res?.skipped ? `, ${res.skipped} already there` : ""}`);
          },
          null,
          setErr,
        );
        setBusy(false);
        if (ok) done(true);
      }}
    >
      <Head title="Import history" sub="From a CSV or sheet you upload or paste" done={() => done(null)} />
      <div className="ed-body">
        <p className="muted">
          Re-importing is safe: orders already imported are skipped. Imported orders are marked completed and paid by the client, with no boosters yet (unless the sheet names them), so you can assign and finalize them in the Ledger.
        </p>
        <label>
          Game
          <select name="game" value={game} onChange={(e) => setGame(e.target.value)}>
            {games.length ? games.map((g) => <option key={g.slug} value={g.slug}>{g.name}</option>) : <option value="">(add a game first)</option>}
          </select>
        </label>
        <div className="hub-actions">
          <label className="btn ghost sm filebtn">
            Upload CSV or JSON
            <input type="file" accept=".csv,.tsv,.json,text/csv,application/json" hidden id="im-file" onChange={(e) => void onFile(e.target.files?.[0])} />
          </label>
        </div>
        <label>
          …or paste rows copied from the sheet (include the header row)
          <textarea
            name="paste"
            rows={4}
            placeholder="Price,Date,Code,Type,Runs,key,Price,Currency,Rate,Buyer,Boost From …"
            onChange={(e) => e.target.value.trim().length > 20 && fromText(e.target.value)}
          />
        </label>
        <div id="im-prev" className="muted">
          {rows.length ? (
            <>
              <b>{rows.length}</b> orders · total <b>{usd(total)}</b> · {rows.filter((r) => r.shares.length).length} with boosters named · {day(rows[0]!.date)} to {day(rows[rows.length - 1]!.date)}
            </>
          ) : (
            "Nothing loaded yet."
          )}
        </div>
        <p className="err" id="im-err" role="alert">
          {err}
        </p>
      </div>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button type="submit" className={btn("primary")} id="im-go" disabled={!rows.length || !game || busy}>
          {busy ? "Importing…" : "Import"}
        </button>
      </div>
    </form>
  );
}
