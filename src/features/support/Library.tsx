"use client";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { can, useAuth } from "@/features/auth/store";
import { chatCannedDelete, chatCannedSave, chatKbDelete, chatKbSave } from "@/features/admin/admin-writes";
import { supabase } from "@/lib/supabase/client";
import { chatCanned, chatKb } from "@/lib/supabase/table-reads";
import * as C from "@/lib/supabase/rpc/chat";
import { downloadFile, missing, transcriptsCsv, type Transcript } from "./lib";

const run = async <T,>(fn: () => Promise<T>, ok?: string) => {
  try {
    const v = await fn();
    if (ok) toast(ok);
    return { ok: true as const, v };
  } catch (e) {
    toast((e as Error).message || String(e), true);
    return { ok: false as const };
  }
};

type Kb = { id?: string; question?: string; answer?: string; visible?: boolean; sort_order?: number };
export function KnowledgeBase() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["sup-kb"], queryFn: () => chatKb(supabase()) as unknown as Promise<Kb[]> });
  const reload = () => qc.refetchQueries({ queryKey: ["sup-kb"] });
  if (q.error) return <p className="err" role="alert">{missing(q.error)}</p>;
  if (!q.data) return <p className="muted" aria-busy="true">Loading…</p>;
  return (
    <>
      <p className="muted">Extra questions and answers the agent uses, next to the site FAQ, buyer protection and the catalog.</p>
      <ul className="plain sup-kb">
        {q.data.map((k) => <li key={k.id}><KbForm k={k} reload={reload} /></li>)}
        <li><KbForm k={{}} reload={reload} /></li>
      </ul>
    </>
  );
}
function KbForm({ k, reload }: { k: Kb; reload: () => Promise<unknown> }) {
  const [key, setKey] = useState(0);
  return (
    <form
      key={key}
      className="sup-kb-f"
      data-kb={k.id || ""}
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget, x = Object.fromEntries(new FormData(f)) as Record<string, string>;
        const r = await run(() => chatKbSave({ id: k.id || null, question: x.question!, answer: x.answer!, visible: (f.elements.namedItem("visible") as HTMLInputElement).checked, sort_order: x.sort_order }), "Saved");
        if (r.ok) {
          await reload();
          if (!k.id) setKey((n) => n + 1);
        }
      }}
    >
      <label>Question<input name="question" defaultValue={k.question || ""} maxLength={300} required /></label>
      <label>Answer<textarea name="answer" rows={3} maxLength={3000} required defaultValue={k.answer || ""} /></label>
      <div className="row">
        <label className="ck"><input type="checkbox" name="visible" defaultChecked={k.visible !== false} /> The agent uses it</label>
        <label>Order<input name="sort_order" type="number" defaultValue={k.sort_order ?? 0} style={{ width: "6em" }} /></label>
        <button className={btn(k.id ? "ghost sm" : "primary sm")}>{k.id ? "Save" : "Add"}</button>
        {k.id ? (
          <button type="button" className={btn("ghost sm") + " danger"} onClick={async () => confirm("Delete this question?") && (await run(() => chatKbDelete(k.id!), "Deleted")).ok && (await reload())}>
            Delete
          </button>
        ) : null}
      </div>
    </form>
  );
}

type Can = { id?: string; title?: string; body?: string };
export function Canned() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["sup-canned"], queryFn: () => chatCanned(supabase()) as unknown as Promise<Can[]> });
  const reload = async () => {
    await qc.refetchQueries({ queryKey: ["sup-canned"] });
  };
  if (q.error) return <p className="err" role="alert">{missing(q.error)}</p>;
  if (!q.data) return <p className="muted" aria-busy="true">Loading…</p>;
  return (
    <>
      <p className="muted">Ready answers for the Support Inbox. Everyone with the Chat permission can use and edit them.</p>
      <ul className="plain sup-kb">
        {q.data.map((c) => <li key={c.id}><CannedForm c={c} reload={reload} /></li>)}
        <li><CannedForm c={{}} reload={reload} /></li>
      </ul>
    </>
  );
}
function CannedForm({ c, reload }: { c: Can; reload: () => Promise<unknown> }) {
  const [key, setKey] = useState(0);
  return (
    <form
      key={key}
      className="sup-can-f"
      data-can={c.id || ""}
      onSubmit={async (e) => {
        e.preventDefault();
        const x = Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>;
        if ((await run(() => chatCannedSave({ id: c.id || null, title: x.title!, body: x.body! }), "Saved")).ok) {
          await reload();
          if (!c.id) setKey((n) => n + 1);
        }
      }}
    >
      <label>Title<input name="title" defaultValue={c.title || ""} maxLength={80} required /></label>
      <label>Text<textarea name="body" rows={3} maxLength={2000} required defaultValue={c.body || ""} /></label>
      <div className="row">
        <button className={btn(c.id ? "ghost sm" : "primary sm")}>{c.id ? "Save" : "Add"}</button>
        {c.id ? (
          <button type="button" className={btn("ghost sm") + " danger"} onClick={async () => confirm("Delete this canned reply?") && (await run(() => chatCannedDelete(c.id!), "Deleted")).ok && (await reload())}>
            Delete
          </button>
        ) : null}
      </div>
    </form>
  );
}

export function Transcripts() {
  const auth = useAuth();
  const [{ today, month }] = useState(() => ({
    today: new Date().toISOString().slice(0, 10),
    month: new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10),
  }));
  return (
    <>
      <form
        id="sup-export"
        className="sup-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = e.currentTarget, sub = (e.nativeEvent as SubmitEvent).submitter as HTMLButtonElement | null;
          const fmt = sub?.value || "csv", from = (f.elements.namedItem("from") as HTMLInputElement).value, to = (f.elements.namedItem("to") as HTMLInputElement).value;
          const r = await run(() => C.chatExport<Transcript[]>(null, new Date(from + "T00:00:00").toISOString(), new Date(new Date(to + "T00:00:00").getTime() + 864e5).toISOString()));
          if (!r.ok) return;
          const list = r.v ?? [];
          if (fmt === "json") downloadFile(`chats-${from}-${to}.json`, JSON.stringify(list, null, 2), "application/json");
          else downloadFile(`chats-${from}-${to}.csv`, transcriptsCsv(list), "text/csv");
          toast(`${list.length} chat(s) exported`);
        }}
      >
        <fieldset>
          <legend>Export transcripts</legend>
          <div className="two">
            <label>From<input type="date" name="from" defaultValue={month} /></label>
            <label>To<input type="date" name="to" defaultValue={today} /></label>
          </div>
          <div className="row">
            <button className={btn("primary")} name="fmt" value="csv">Download CSV</button>
            <button className={btn("ghost")} name="fmt" value="json">Download JSON</button>
          </div>
        </fieldset>
      </form>
      {can(auth, "users") || auth.access.owner ? (
        <form
          id="sup-delete"
          className="sup-form"
          onSubmit={async (e) => {
            e.preventDefault();
            const f = e.currentTarget, x = Object.fromEntries(new FormData(f)) as Record<string, string>;
            if (x.confirm !== "DELETE") return;
            const r = await run(() => C.chatDelete(null, x.email!.trim()));
            if (r.ok) {
              toast(`${r.v ?? 0} chat(s) deleted`);
              f.reset();
            }
          }}
        >
          <fieldset>
            <legend>Delete on request (privacy)</legend>
            <p className="muted">Deletes every chat of this person (guest chats with this e-mail and chats of the account with this e-mail). It cannot be undone and is written to the audit log.</p>
            <label>E-mail<input type="email" name="email" required autoComplete="off" /></label>
            <label>Type DELETE to confirm<input name="confirm" required pattern="DELETE" autoComplete="off" /></label>
            <button className={btn("ghost") + " danger"}>Delete their chats</button>
          </fieldset>
        </form>
      ) : (
        <p className="muted">Deleting transcripts needs the Users permission.</p>
      )}
    </>
  );
}
