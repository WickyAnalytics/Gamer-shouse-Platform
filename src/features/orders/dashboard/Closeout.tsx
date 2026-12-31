"use client";
import Link from "next/link";
import { routes } from "@/lib/routes";
import { withOwnReason } from "@/features/orders/own-reason";
import { money } from "@/features/pricing/lib/money";
import { useEffect, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";
import { supabase } from "@/lib/supabase/client";
import {
  orderCloseout,
  recordPayout,
  reviewOrderProof,
  sendBackProof,
  submitJobProof,
  type Closeout,
} from "@/lib/supabase/rpc/orders";
import { proofUrl, uploadProof } from "@/lib/supabase/storage";
import { fmt } from "../types";

// Admin check and payout (20_closeout.sql), in a plain layout on the existing dialog styles (the redesign restyles it later).
//   Booster: "Send proof" = upload screenshots of the finished work. The order stays In progress.
//   Admin:   look at the screenshots, then tick "Checked" (this completes the order) or "Send back" with a note.
//            After paying the booster, tick "Payment sent" and add a screenshot of the payment.
// The database checks every step again (who, which order, which state).

type Proof = Closeout["proofs"][number];
type Pick = { files: File[]; urls: string[] };

const errText = (e: unknown) => (e as Error)?.message || String(e);

function Files({ label, pick, set, id }: { label: string; pick: Pick; set: (p: Pick) => void; id: string }) {
  useEffect(() => () => pick.urls.forEach((u) => URL.revokeObjectURL(u)), [pick]);
  return (
    <div>
      <label htmlFor={id}>{label}</label>
      <input
        id={id}
        type="file"
        accept="image/png,image/jpeg,image/webp"
        multiple
        onChange={(e) => {
          const files = Array.from(e.target.files ?? []).slice(0, 10);
          set({ files, urls: files.map((f) => URL.createObjectURL(f)) });
        }}
      />
      {pick.urls.length ? (
        <div className="proof-grid">
          {pick.urls.map((u, i) => (
            // eslint-disable-next-line @next/next/no-img-element
            <img key={u} src={u} alt={`Screenshot ${i + 1} to send`} />
          ))}
        </div>
      ) : null}
    </div>
  );
}

/** Screenshots already sent, opened through 10-minute signed links. */
function Shots({ proofs }: { proofs: Proof[] }) {
  const [urls, setUrls] = useState<Record<string, string | null>>({});
  useEffect(() => {
    let live = true;
    void Promise.all(proofs.map(async (p) => [p.path, await proofUrl(supabase(), p.path)] as const)).then((r) => {
      if (live) setUrls(Object.fromEntries(r));
    });
    return () => {
      live = false;
    };
  }, [proofs]);
  if (!proofs.length) return <p className="muted">No screenshots yet.</p>;
  return (
    <div className="proof-grid">
      {proofs.map((p, i) => (
        <figure key={p.path}>
          {urls[p.path] ? (
            <a href={urls[p.path]!} target="_blank" rel="noopener noreferrer" title="Open full size">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={urls[p.path]!} alt={`Screenshot ${i + 1}`} />
            </a>
          ) : (
            <span className="muted">{p.path in urls ? "Can’t open" : "Loading…"}</span>
          )}
          <figcaption className="muted">
            {p.by_name || ""} · {fmt(p.at)}
            {p.note ? <> · {p.note}</> : null}
          </figcaption>
        </figure>
      ))}
    </div>
  );
}

function Head({ title, done }: { title: string; done: () => void }) {
  return (
    <div className="ed-head">
      <ModalTitle asChild>
        <h3>{title}</h3>
      </ModalTitle>
      <button type="button" className="x" aria-label="Close" onClick={done}>
        ×
      </button>
    </div>
  );
}

// ── booster: send proof ──
function SendProof({ o, done }: { o: ProofOrder; done: (ok: boolean) => void }) {
  const [pick, setPick] = useState<Pick>({ files: [], urls: [] });
  const [busy, setBusy] = useState(false);
  const [info, setInfo] = useState<Closeout | null>(null);
  const note = useRef<HTMLTextAreaElement>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    orderCloseout(o.id).then(setInfo, () => setInfo(null));
  }, [o.id]);
  const c = info?.closeout;
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!pick.files.length) return setErr("Add at least one screenshot of the finished work.");
    setBusy(true);
    setErr("");
    try {
      const paths: string[] = [];
      for (const f of pick.files) paths.push(await uploadProof(supabase(), f, o.id, "work"));
      await submitJobProof(o.id, paths, note.current?.value);
      toast("Proof sent. An admin will check it and complete the order.");
      done(true);
    } catch (er) {
      setErr(errText(er));
      setBusy(false);
    }
  };
  return (
    <form className="dlg-form editor" onSubmit={submit} data-proof-form>
      <Head title={`Send proof for ${o.code}`} done={() => done(false)} />
      <div className="ed-body">
        <p className="muted">
          Upload screenshots that show the job is finished. The order stays <b>In progress</b> until an admin checks
          them and completes it.
        </p>
        {c?.work_state === "sent_back" ? (
          <p className="err" role="status">
            The admin sent your last proof back: {c.review_note}
          </p>
        ) : null}
        {c?.work_state === "submitted" ? (
          <p className="muted">You already sent proof. New screenshots are added to it.</p>
        ) : null}
        <Files id="proof-files" label="Screenshots (PNG, JPG or WebP, up to 10)" pick={pick} set={setPick} />
        <label>
          Note for the admin (optional)
          <textarea
            ref={note}
            rows={2}
            maxLength={1000}
            placeholder="For example: rank reached, link to the match history"
          />
        </label>
      </div>
      <p className="err" role="alert">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} onClick={() => done(false)}>
          Cancel
        </button>
        <button className={btn("primary")} type="submit" disabled={busy}>
          {busy ? "Sending…" : "Send proof"}
        </button>
      </div>
    </form>
  );
}

// ── admin: check and payout ──
function Review({ o, done }: { o: ProofOrder; done: (changed: boolean) => void }) {
  const [info, setInfo] = useState<Closeout | null>(null);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const [changed, setChanged] = useState(false);
  const [payOpen, setPayOpen] = useState(false);
  const [pick, setPick] = useState<Pick>({ files: [], urls: [] });
  const backNote = useRef<HTMLTextAreaElement>(null);
  const amount = useRef<HTMLInputElement>(null),
    method = useRef<HTMLInputElement>(null),
    payNote = useRef<HTMLInputElement>(null);
  const load = () => orderCloseout(o.id).then(setInfo, (e) => setErr(errText(e)));
  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [o.id]);
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    setErr("");
    try {
      await fn();
      setChanged(true);
      toast(ok);
      await load();
    } catch (e) {
      setErr(errText(e));
    }
    setBusy(false);
  };
  if (!info)
    return (
      <div className="dlg-form editor">
        <Head title={`Check order ${o.code}`} done={() => done(changed)} />
        <div className="ed-body">
          <p className="muted">{err || "Loading…"}</p>
        </div>
      </div>
    );
  const c = info.closeout,
    work = info.proofs.filter((p) => p.kind === "work"),
    paid = info.proofs.filter((p) => p.kind === "payout");
  const state = c?.work_state ?? "none";
  const canTickChecked =
    info.can_check &&
    !busy &&
    !c?.payout_sent &&
    (state === "submitted" || state === "checked") &&
    (c?.checked || o.status === "in_progress");
  const canPay = info.can_pay && !!c?.checked && !c.payout_sent && !busy && !o.split;
  const savePay = () => {
    if (!pick.files.length) return setErr("Add a screenshot of the payment first.");
    const a = amount.current?.value.trim() ? Number(amount.current.value) : null;
    if (a !== null && (!Number.isFinite(a) || a < 0))
      return setErr("Enter the amount as a number, for example 25 or 25.50.");
    return run(async () => {
      const paths: string[] = [];
      for (const f of pick.files) paths.push(await uploadProof(supabase(), f, o.id, "payout"));
      const note = payNote.current?.value;
      await withOwnReason((why) => recordPayout(o.id, paths, a, method.current?.value, why ?? note));
      setPayOpen(false);
    }, "Payment recorded.");
  };
  return (
    <div className="dlg-form editor" data-closeout>
      <Head title={`Check order ${o.code}`} done={() => done(changed)} />
      <div className="ed-body">
        {o.share_percent != null ? (
          <p data-share>
            Booster&apos;s share of this order: <b>{money(Math.round(+o.total * (100 - +(o.house_percent ?? 0))) / 100)}</b>
          </p>
        ) : null}
        <p>
          Booster: <b>{c?.payee_name || o.assigned_name || "nobody yet"}</b>
          {c?.submitted_at ? <span className="muted"> · proof sent {fmt(c.submitted_at)}</span> : null}
        </p>
        <h4>1. Proof of the finished work</h4>
        {state === "none" ? <p className="muted">The booster has not sent proof yet.</p> : null}
        {state === "sent_back" ? (
          <p className="muted">You sent it back: {c?.review_note}. Waiting for new proof.</p>
        ) : null}
        <Shots proofs={work} />

        <label className="ck">
          <input
            type="checkbox"
            data-ck="checked"
            checked={!!c?.checked}
            disabled={!canTickChecked}
            onChange={(e) => {
              const on = e.target.checked;
              if (
                on &&
                !confirm(`Mark ${o.code} as checked? This completes the order and the customer sees it as Completed.`)
              )
                return;
              if (!on && !confirm(`Remove "Checked"? Order ${o.code} goes back to In progress.`)) return;
              void run(() => withOwnReason((why) => reviewOrderProof(o.id, on, why)), on ? "Checked. The order is completed." : "Back in progress.");
            }}
          />
          <span>
            <b>Checked</b>: I reviewed the proof and talked to the client. This completes the order.
            {c?.checked ? (
              <span className="muted">
                {" "}
                ({c.checked_by_name}, {fmt(c.checked_at)})
              </span>
            ) : null}
          </span>
        </label>
        {info.can_check && state === "submitted" ? (
          <details>
            <summary>Something is wrong? Send it back to the booster</summary>
            <label>
              What needs to be fixed
              <textarea ref={backNote} rows={2} maxLength={1000} />
            </label>
            <button
              type="button"
              className={btn("ghost sm")}
              disabled={busy}
              onClick={() =>
                void run(() => sendBackProof(o.id, backNote.current?.value || ""), "Sent back to the booster.")
              }
            >
              Send back
            </button>
          </details>
        ) : null}
        {!info.can_check ? <p className="muted">Only an admin with the Orders permission can tick Checked.</p> : null}

        <h4>2. Pay the booster</h4>
        <label className="ck">
          <input
            type="checkbox"
            data-ck="paid"
            checked={!!c?.payout_sent || payOpen}
            disabled={!canPay}
            onChange={(e) => setPayOpen(e.target.checked)}
          />
          <span>
            <b>Payment sent</b> to the booster (needs a screenshot of the payment)
            {c?.payout_sent ? (
              <span className="muted">
                {" "}
                ({c.payout_by_name}, {fmt(c.payout_at)}
                {c.payout_amount != null ? ` · $${c.payout_amount}` : ""}
                {c.payout_method ? ` · ${c.payout_method}` : ""}
                {c.payout_note ? ` · ${c.payout_note}` : ""})
              </span>
            ) : null}
          </span>
        </label>
        {o.split && !c?.payout_sent ? (
          <p className="muted" data-paid-in-hub>
            This order has a split, so it is paid in the <Link href={routes.hub()}>Team hub</Link>.
          </p>
        ) : null}
        {!c?.checked && !c?.payout_sent ? (
          <p className="muted">Tick Checked first. Payment comes after the work is checked.</p>
        ) : null}
        {c?.checked && !info.can_pay ? (
          <p className="muted">Only an admin with the Payouts permission can record a payment.</p>
        ) : null}
        {payOpen && canPay ? (
          <div data-payform>
            <Files id="pay-files" label="Screenshot of the payment (required)" pick={pick} set={setPick} />
            <div className="two">
              <label>
                Amount in USD (optional)
                <input ref={amount} inputMode="decimal" placeholder="25.00" />
              </label>
              <label>
                Paid with (optional)
                <input ref={method} maxLength={80} placeholder="PayPal, Binance, bank…" />
              </label>
            </div>
            <label>
              Note (optional)
              <input ref={payNote} maxLength={1000} placeholder="Transaction ID" />
            </label>
            <button type="button" className={btn("primary sm")} disabled={busy} onClick={() => void savePay()}>
              {busy ? "Saving…" : "Save payment"}
            </button>
          </div>
        ) : null}
        {paid.length ? <Shots proofs={paid} /> : null}
      </div>
      <p className="err" role="alert">
        {err}
      </p>
      <div className="row">
        <button type="button" className={btn("ghost")} onClick={() => done(changed)}>
          Close
        </button>
      </div>
    </div>
  );
}

/** What these dialogs need. The Jobs page passes the job reference as `code` (47). */
export type ProofOrder = {
  id: string;
  code: string;
  status: string;
  assigned_name: string | null;
  total: number;
  share_percent?: number | null;
  house_percent?: number | null;
  /** 48: the order has a split, so the Team hub pays it */
  split?: boolean;
};
/** Resolves true when proof was sent. */
export const openSendProof = (o: ProofOrder) =>
  openDialog<boolean>(`Send proof for ${o.code}`, (done) => <SendProof o={o} done={(ok) => done(ok)} />).then(
    (r) => !!r,
  );
/** Resolves true when something changed (so the list reloads). */
export const openCloseout = (o: ProofOrder) =>
  openDialog<boolean>(`Check order ${o.code}`, (done) => <Review o={o} done={(ch) => done(ch)} />).then((r) => !!r);
