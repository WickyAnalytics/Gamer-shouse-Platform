"use client";
import { useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";
import { importCatalog } from "@/lib/supabase/rpc/catalog";
import { toImport } from "../lib/catalog-convert";

type Part = { added: string[]; merged: string[]; skipped: string[] };
type Report = { dry_run?: boolean; summary: string; games: Part; categories: Part; services: Part; invalid?: string[] };
const List = ({ title, arr }: { title: string; arr: string[] }) =>
  arr.length ? (
    <details>
      <summary>{title} ({arr.length})</summary>
      <ul>
        {arr.slice(0, 400).map((x, i) => <li key={i}>{x}</li>)}
        {arr.length > 400 ? <li>… and {arr.length - 400} more</li> : null}
      </ul>
    </details>
  ) : null;
const cap = (k: string) => k[0]!.toUpperCase() + k.slice(1);
function ReportView({ r }: { r: Report }) {
  return (
    <>
      <p className="imp-sum"><b>{r.dry_run ? "Preview (nothing changed yet)" : "Done"}.</b> {r.summary}</p>
      {(["games", "categories", "services"] as const).map((k) => (
        <div key={k}>
          <List title={`${cap(k)} added (hidden)`} arr={r[k].added} />
          <List title={`${cap(k)} merged: yours kept, empty fields filled`} arr={r[k].merged} />
          <List title={`${cap(k)} skipped: already there`} arr={r[k].skipped} />
        </div>
      ))}
      <List title="Left out (invalid)" arr={r.invalid || []} />
    </>
  );
}

/** Import catalog: pick the catalog file, read the dry-run preview, then import (legacy catalog.openCatalogImport). */
export function openCatalogImport(team: string | undefined, done: () => Promise<unknown>) {
  return openDialog<boolean>("Import catalog", (close) => <View team={team} done={done} close={close} />, "wide");
}
function View({ team, done, close }: { team?: string; done: () => Promise<unknown>; close: (v: boolean | null) => void }) {
  const [payload, setPayload] = useState<ReturnType<typeof toImport> | null>(null);
  const [name, setName] = useState("");
  const [rep, setRep] = useState<Report | null>(null);
  const [msg, setMsg] = useState("");
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const pick = async (file: File | undefined) => {
    if (!file) return;
    setErr("");
    setRep(null);
    setMsg("Reading…");
    setPayload(null);
    setName(file.name);
    try {
      if (file.size > 5e6) throw new Error("This file is too big for a catalog (over 5 MB)");
      const p = toImport(JSON.parse(await file.text()));
      setRep((await importCatalog(p as never, true, team)) as Report);
      setPayload(p);
    } catch (x) {
      setErr((x as Error).message);
    }
    setMsg("");
  };
  return (
    <form
      className="dlg-form editor wide"
      onSubmit={async (e) => {
        e.preventDefault();
        if (!payload || busy) return;
        setBusy(true);
        setErr("");
        setMsg("Importing…");
        try {
          setRep((await importCatalog(payload as never, false, team)) as Report);
          toast("Catalog imported. New items are hidden until you press Show.");
          setPayload(null);
          await done();
        } catch (x) {
          setErr((x as Error).message);
        }
        setMsg("");
        setBusy(false);
      }}
    >
      <div className="ed-head">
        <ModalTitle asChild><h3>Import catalog</h3></ModalTitle>
        <button type="button" className="x" aria-label="Close" onClick={() => close(null)}>×</button>
      </div>
      <div className="ed-body">
        <p className="muted">
          Pick the catalog file (<b>blazingboost-catalog.json</b> or <b>catalog-import.json</b>). You first see a preview. Nothing changes until you press <b>Import</b>. Everything new is added <b>hidden</b>. Your existing games, categories and services win: only their empty fields are filled, and prices are never changed.
        </p>
        <label className="btn ghost">
          Choose file
          <input type="file" id="cat-file" accept=".json,application/json" hidden onChange={(e) => void pick(e.target.files?.[0])} />
        </label>{" "}
        <span id="cat-name" className="muted">{name}</span>
        <div id="cat-rep" className="imp-rep" role="status" aria-live="polite">
          {msg || (rep ? <ReportView r={rep} /> : null)}
        </div>
      </div>
      <p className="err" id="ed-err" role="alert">{err}</p>
      <div className="row">
        <button type="button" className={btn("ghost")} onClick={() => close(null)}>Close</button>
        <button className={btn("primary")} type="submit" id="cat-go" disabled={!payload || busy}>Import</button>
      </div>
    </form>
  );
}
