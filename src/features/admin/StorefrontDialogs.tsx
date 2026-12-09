"use client";
import { useEffect, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { AdminIcon } from "@/components/ui/Media";
import { toast } from "@/components/ui/Toast";
import { supabase } from "@/lib/supabase/client";
import { listDiscounts, type ListedTeam, type Row } from "@/lib/supabase/table-reads";
import { useStore } from "@/features/catalog/use-store";
import { rowsToServices, type ImportedService } from "@/features/catalog/editor/price-import";
import type { HomeSection } from "@/features/homepage/lib/sections";
import { openDialog } from "./dialog-host";
import { deleteDiscount, saveDiscount, updateDiscount } from "./admin-writes";

// Smaller storefront dialogs (legacy admin.openImport / openSections, app.openDiscounts / openTeamsManager).

function Head({ title, done }: { title: string; done: () => void }) {
  return (
    <div className="ed-head">
      <ModalTitle asChild>
        <h3>{title}</h3>
      </ModalTitle>
      <button type="button" className="x" data-cancel aria-label="Close" onClick={done}>
        ×
      </button>
    </div>
  );
}

// ── price import: paste rows copied from Excel / Google Sheets (or CSV text) ──
function ImportForm({ gameName, done }: { gameName: string; done: (v: ImportedService[] | null) => void }) {
  const [rows, setRows] = useState<ImportedService[]>([]);
  const [err, setErr] = useState("");
  return (
    <form
      className="dlg-form editor"
      onSubmit={(e) => {
        e.preventDefault();
        if (!rows.length) return setErr("Paste at least one row first.");
        done(rows);
      }}
    >
      <Head title={`Import prices for ${gameName}`} done={() => done(null)} />
      <div className="ed-body">
        <p className="muted">
          In Excel or Google Sheets, select your rows and copy them, then paste below. Columns, in order:{" "}
          <b>Category, Service, Price, ETA, Notes</b>. A header row is optional. Leave Price empty (or write Quote) for
          custom quotes. New rows are added after your current services.
        </p>
        <textarea
          id="imp-text"
          rows={10}
          placeholder={"Category\tService\tPrice\tETA\tNotes"}
          aria-label="Rows to import"
          onChange={(e) => setRows(rowsToServices(e.target.value))}
        />
        <p id="imp-sum" className="muted">
          {rows.length
            ? `${rows.length} services in ${new Set(rows.map((r) => r.category)).size} categories, ready to import.`
            : ""}
        </p>
      </div>
      <p className="err" id="ed-err">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={() => done(null)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit">
          Import
        </button>
      </div>
    </form>
  );
}
export const openImport = (gameName: string) =>
  openDialog<ImportedService[]>(`Import prices for ${gameName}`, (done) => (
    <ImportForm gameName={gameName} done={done} />
  ));

// ── homepage sections: show/hide and order (saved in Site settings as home_sections) ──
type Sec = { k: HomeSection; on: boolean };
function SectionsForm({
  order,
  names,
  done,
}: {
  order: Sec[];
  names: ReadonlyArray<readonly [HomeSection, string]>;
  done: (v: string[] | null) => void;
}) {
  const label = Object.fromEntries(names) as Record<string, string>;
  const [rows, setRows] = useState<Sec[]>(() => order.map((x) => ({ ...x })));
  const focus = useRef<string | null>(null);
  const list = useRef<HTMLOListElement>(null);
  useEffect(() => {
    if (focus.current) list.current?.querySelector<HTMLElement>(focus.current)?.focus();
    focus.current = null;
  }, [rows]);
  const mv = (i: number, d: number) => {
    const j = i + d;
    if (j < 0 || j >= rows.length) return;
    const next = [...rows];
    [next[i], next[j]] = [next[j]!, next[i]!];
    focus.current = `[data-mv="${d}"][data-i="${j}"]`;
    setRows(next);
  };
  return (
    <form
      className="dlg-form editor"
      onSubmit={(e) => {
        e.preventDefault();
        done(rows.map((r) => (r.on ? "" : "!") + r.k));
      }}
    >
      <Head title="Arrange homepage" done={() => done(null)} />
      <div className="ed-body">
        <p className="muted">
          Tick the sections to show and move them up or down. Texts are edited in <b>Site settings</b>.
        </p>
        <ol className="sec-list" ref={list}>
          {rows.map((r, i) => (
            <li key={r.k}>
              <label>
                <input
                  type="checkbox"
                  data-i={i}
                  checked={r.on}
                  onChange={(e) => setRows(rows.map((x, n) => (n === i ? { ...x, on: e.target.checked } : x)))}
                />{" "}
                {label[r.k] || r.k}
              </label>
              <span>
                <button
                  type="button"
                  data-mv="-1"
                  data-i={i}
                  aria-label={`Move ${label[r.k]} up`}
                  disabled={!i}
                  onClick={() => mv(i, -1)}
                >
                  ↑
                </button>
                <button
                  type="button"
                  data-mv="1"
                  data-i={i}
                  aria-label={`Move ${label[r.k]} down`}
                  disabled={i >= rows.length - 1}
                  onClick={() => mv(i, 1)}
                >
                  ↓
                </button>
              </span>
            </li>
          ))}
        </ol>
      </div>
      <div className="row">
        <button
          type="button"
          className={btn("ghost")}
          data-reset
          onClick={() => setRows(names.map(([k]) => ({ k, on: k !== "runs" })))}
        >
          Default order
        </button>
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
export const openSections = (order: Sec[], names: ReadonlyArray<readonly [HomeSection, string]>) =>
  openDialog<string[]>("Arrange homepage", (done) => <SectionsForm order={order} names={names} done={done} />);

// ── discount codes ──
type Disc = Row<"discount_codes">;
function DiscountsView({ done }: { done: () => void }) {
  const [rows, setRows] = useState<Disc[]>([]);
  const [err, setErr] = useState("");
  const load = async () => {
    try {
      setRows((await listDiscounts(supabase())) as Disc[]);
    } catch (e) {
      setRows([]);
      toast((e as Error).message, true);
    }
  };
  useEffect(() => {
    let live = true;
    listDiscounts(supabase()).then(
      (r) => live && setRows(r as Disc[]),
      (e: Error) => toast(e.message, true),
    );
    return () => {
      live = false;
    };
  }, []);
  const act = async (r: Disc, kind: "toggle" | "del") => {
    try {
      if (kind === "del") await deleteDiscount(r.id);
      else await updateDiscount(r.id, { active: !r.active });
    } catch (e) {
      toast((e as Error).message, true);
    }
    await load();
  };
  return (
    <div className="dlg-form editor">
      <Head title="Discount codes" done={done} />
      <div className="ed-body">
        <p className="muted">
          Clients type a code in their cart and get the percentage off. Codes are checked by the database.
        </p>
        <ul className="members tm-list">
          {rows.length ? (
            rows.map((r) => (
              <li key={r.id} data-did={r.id}>
                <span className="tm-name">
                  <b>{r.code}</b> {r.percent}% off{r.active ? null : <span className="badge-hidden">Off</span>}
                  <small className="muted">
                    {" "}
                    · used {r.uses}
                    {r.max_uses ? " of " + r.max_uses : ""}
                    {r.min_total ? " · min $" + r.min_total : ""}
                  </small>
                </span>
                <span className="tm-btns">
                  <button className={btn("ghost sm")} data-dc="toggle" onClick={() => void act(r, "toggle")}>
                    {r.active ? "Turn off" : "Turn on"}
                  </button>
                  <button className={btn("ghost sm") + " danger-b"} data-dc="del" onClick={() => void act(r, "del")}>
                    Delete
                  </button>
                </span>
              </li>
            ))
          ) : (
            <li className="muted">No codes yet.</li>
          )}
        </ul>
        <form
          id="dc-form"
          className="two"
          onSubmit={async (e) => {
            e.preventDefault();
            const f = e.currentTarget,
              v = (n: string) => (f.elements.namedItem(n) as HTMLInputElement).value;
            try {
              await saveDiscount({
                code: v("code").trim().toUpperCase(),
                percent: +v("percent"),
                max_uses: v("max") ? +v("max") : null,
                min_total: v("min") ? +v("min") : null,
              });
              setErr("");
              await load();
            } catch (er) {
              const m = (er as Error).message;
              setErr(/duplicate|unique/i.test(m) ? "That code already exists." : m);
            }
          }}
        >
          <label>
            Code
            <input name="code" required minLength={3} maxLength={30} placeholder="WINTER10" />
          </label>
          <label>
            Percent off
            <input name="percent" type="number" min={1} max={90} required defaultValue={10} />
          </label>
          <label>
            Max uses (optional)
            <input name="max" type="number" min={1} />
          </label>
          <label>
            Minimum order $ (optional)
            <input name="min" type="number" min={1} />
          </label>
          <button className={btn("primary sm")} type="submit">
            Add code
          </button>
        </form>
        <p className="err" id="dc-err" role="alert">
          {err}
        </p>
      </div>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={done}>
          Close
        </button>
      </div>
    </div>
  );
}
export const openDiscounts = () =>
  openDialog<null>("Discount codes", (done) => <DiscountsView done={() => done(null)} />);

// ── teams (marketplace) ──
export type TeamAct = "add-team" | "edit-team" | "team-settings" | "del-team";
function TeamsView({ act, done }: { act: (k: TeamAct, id?: string) => Promise<void>; done: () => void }) {
  const teams: ListedTeam[] = useStore().data?.teams ?? [];
  const run = (k: TeamAct, id?: string) => act(k, id);
  return (
    <div className="dlg-form editor">
      <Head title="Teams" done={done} />
      <div className="ed-body">
        <p className="muted">
          Each team has its own page, logo, Discord channel (webhook) and members. Clients can choose a team when they
          order, and you decide who takes every order.
        </p>
        <ul className="members tm-list">
          {teams.map((t) => (
            <li key={t.id} data-tid={t.id}>
              <span className="tm-name">
                <AdminIcon value={t.logo} className="tm-logo" />
                <b>{t.name}</b>
                {t.is_host ? (
                  <>
                    {" "}
                    <span className="badge">main team</span>
                  </>
                ) : null}
                {t.listed ? null : (
                  <>
                    {" "}
                    <span className="badge-hidden">Hidden</span>
                  </>
                )}
              </span>
              <span className="tm-btns">
                <button className={btn("ghost sm")} data-tm="edit-team" onClick={() => void run("edit-team", t.id)}>
                  Edit profile
                </button>
                <button
                  className={btn("ghost sm")}
                  data-tm="team-settings"
                  onClick={() => void run("team-settings", t.id)}
                >
                  Discord &amp; members
                </button>
                {t.is_host ? null : (
                  <button
                    className={btn("ghost sm") + " danger-b"}
                    data-tm="del-team"
                    onClick={() => void run("del-team", t.id)}
                  >
                    Delete
                  </button>
                )}
              </span>
            </li>
          ))}
        </ul>
        <div className="row l">
          <button className={btn("primary sm")} data-tm="add-team" onClick={() => void run("add-team")}>
            + Add team
          </button>
        </div>
      </div>
      <div className="row">
        <button type="button" className={btn("ghost")} data-cancel onClick={done}>
          Close
        </button>
      </div>
    </div>
  );
}
export const openTeamsManager = (act: (k: TeamAct, id?: string) => Promise<void>) =>
  openDialog<null>("Teams", (done) => <TeamsView act={act} done={() => done(null)} />);
