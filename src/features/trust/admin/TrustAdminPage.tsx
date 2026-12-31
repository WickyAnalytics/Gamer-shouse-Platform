"use client";
import Link from "next/link";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { can, useAuth } from "@/features/auth/store";
import { RoleGate } from "@/features/auth/RoleGate";
import { useTab } from "@/features/auth/use-tab";
import { runAdminAction } from "@/features/admin/actions";
import { RefundsPanel } from "@/features/refunds/Refunds";
import { LedgerAdminPanel } from "@/features/ledger/Ledger";
import { PaymentList } from "@/features/payouts/PaymentList";
import { ReviewCard } from "@/features/trust/ReviewCard";
import { money } from "@/features/pricing/lib/money";
import * as T from "@/lib/supabase/rpc/trust";
import * as P from "@/lib/supabase/rpc/payments";
import { refundRequest } from "@/lib/supabase/rpc/refunds";
import { trustSettings } from "@/lib/supabase/table-reads";
import { supabase } from "@/lib/supabase/client";
import { routes } from "@/lib/routes";
import { openResolve, openReviewEditor, type AdminReview } from "./TrustDialogs";

const when = (t?: string | null) => (t ? new Date(t).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "");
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
const ST: Record<string, string> = { pending: "Waiting for approval", published: "Published", hidden: "Hidden", removed: "Removed" };
const REASON: Record<string, string> = { not_started: "Not started", not_finished: "Not finished", not_as_described: "Not as described", account_problem: "Account problem", payment: "Payment", other: "Other" };
const RES: Record<string, string> = { full_refund: "Full refund", partial_refund: "Partial refund", redo: "Redo the order", reject: "Rejected" };
const PST: Record<string, string> = { created: "Started", pending: "Waiting", paid: "Paid", partial: "Part paid", failed: "Failed", expired: "Expired", cancelled: "Cancelled", refunded: "Refunded" };

const LABEL: Record<string, string> = { reviews: "Reviews", disputes: "Problem reports", settings: "Settings", payments: "Payments", refunds: "Refunds", payouts: "Payment list", ledger: "Money ledger" };
/** Reviews & problem reports, payments and trust settings (legacy trust.js admin; /trust/<tab>/). */
export function TrustAdminPage({ tab: tabParam }: { tab?: string }) {
  const { tab, tabs } = useTab("/trust/", tabParam);
  const nav = (
    <nav className="sup-tabs" aria-label="Sections">
      {tabs.map((k) => (
        <Link key={k} className={`chip ${tab === k ? "on" : ""}`} aria-current={tab === k ? "page" : undefined} href={routes.trust(k)}>{LABEL[k]}</Link>
      ))}
    </nav>
  );
  return (
    <RoleGate path={tab ? routes.trust(tab) : "/trust/"} title={{ payments: "Payments", refunds: "Refunds", payouts: "Payment list", ledger: "Money ledger" }[tab ?? ""] ?? "Reviews & problem reports"}>
      <div className="wrap support trust-admin">
        <div className="sec-head">
          <div>
            {tab === "refunds" ? (
              <>
                <h1>Refunds</h1>
                <p className="muted">Give a client their money back, in full, and keep the books right.</p>
              </>
            ) : tab === "payouts" ? (
              <>
                <h1>Payment list</h1>
                <p className="muted">Each booster with all the finished orders you can pay now. Send the money once, then record it here.</p>
              </>
            ) : tab === "ledger" ? (
              <>
                <h1>Money ledger</h1>
                <p className="muted">What each booster earned, what the house kept and what was paid. Append-only.</p>
              </>
            ) : tab === "payments" ? (
              <>
                <h1>Payments</h1>
                <p className="muted">Online payments by PayPal and crypto. An order becomes “Paid” only when PayPal or NOWPayments confirms the full amount.</p>
              </>
            ) : (
              <>
                <h1>Reviews &amp; problem reports</h1>
                <p className="muted">Reviews written by clients after a completed order are marked “Verified order”. Removing a review only hides it, so it can be restored.</p>
              </>
            )}
          </div>
        </div>
        {nav}
        {tab === "reviews" ? <Reviews /> : null}
        {tab === "disputes" ? <Disputes /> : null}
        {tab === "settings" ? <Settings /> : null}
        {tab === "payments" ? <Payments /> : null}
        {tab === "refunds" ? <RefundsPanel /> : null}
        {tab === "payouts" ? <PaymentList /> : null}
        {tab === "ledger" ? <LedgerAdminPanel /> : null}
      </div>
    </RoleGate>
  );
}

function Reviews() {
  const auth = useAuth();
  const qc = useQueryClient();
  const [f, setF] = useState({ q: "", status: "all" });
  const q = useQuery({ queryKey: ["tr-reviews", f.q, f.status], queryFn: () => T.reviewsAdmin<AdminReview[]>(f.status, f.q) });
  const reload = () => qc.refetchQueries({ queryKey: ["tr-reviews"] });
  const content = can(auth, "content");
  const l = q.data;
  const mod = async (id: string, st: string) => {
    if ((await run(() => T.reviewModerate(id, st), st === "removed" ? "Removed (you can restore it from the Removed list)" : "Saved")).ok) await reload();
  };
  return (
    <>
      <form
        id="tr-filter"
        className="row tr-filter"
        role="search"
        onSubmit={(e) => {
          e.preventDefault();
          const el = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
          setF({ q: el.q!.value.trim(), status: el.status!.value });
        }}
      >
        <label className="sr-only" htmlFor="tr-q">Search reviews</label>
        <input id="tr-q" name="q" defaultValue={f.q} placeholder="Search name, words, game" />
        <label className="sr-only" htmlFor="tr-st">Status</label>
        <select id="tr-st" name="status" defaultValue={f.status}>
          {[["all", "All"], ...Object.entries(ST)].map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <button className={btn("ghost sm")}>Filter</button>
        {content ? <button type="button" className={btn("primary sm")} onClick={() => void openReviewEditor(null, () => void reload())}>+ Add review</button> : null}
      </form>
      {q.error ? (
        <p className="err">{(q.error as Error).message}</p>
      ) : !l ? (
        <p className="muted" aria-busy="true">Loading…</p>
      ) : !l.length ? (
        <p className="muted">No reviews here.</p>
      ) : (
        <ul className="tr-list">
          {l.map((r) => (
            <li key={r.id} className={`tr-item st-${r.status}`}>
              <ReviewCard r={r as never} />
              <div className="tr-acts">
                <span className="st-tag">{ST[r.status]}</span>
                <small className="muted">
                  {r.source === "order" ? "From an order" : r.source === "chat" ? "From a chat" : r.source === "admin" ? "Added by an admin" : "From the old reviews"}
                  {r.order_code ? <> · <Link href={routes.track(r.order_code)}>{r.order_code}</Link></> : null}
                  {r.thread_id && can(auth, "chat") ? <> · <Link href={routes.support("inbox", r.thread_id)}>open chat</Link></> : null}
                </small>
                <div className="row">
                  {r.can_moderate ? (
                    <>
                      {r.status === "published" ? (
                        <button type="button" className={btn("ghost sm")} onClick={() => void mod(r.id, "hidden")}>Hide</button>
                      ) : (
                        <button type="button" className={btn("ghost sm")} onClick={() => void mod(r.id, "published")}>{r.status === "removed" ? "Restore" : "Publish"}</button>
                      )}
                      {r.status !== "removed" ? <button type="button" className={btn("ghost sm") + " danger"} onClick={() => void mod(r.id, "removed")}>Remove</button> : null}
                    </>
                  ) : null}
                  {content && r.status === "published" ? (
                    <button
                      type="button"
                      className={btn("ghost sm")}
                      aria-pressed={!!r.featured_home}
                      onClick={async () => (await run(() => T.reviewFeature(r.id, "home", !r.featured_home), r.featured_home ? "Highlight removed" : "Highlighted")).ok && (await reload())}
                    >
                      {r.featured_home ? "★ On homepage" : "Show first on homepage"}
                    </button>
                  ) : null}
                  {r.can_feature_team && r.team && r.status === "published" ? (
                    <button type="button" className={btn("ghost sm")} aria-pressed={!!r.featured_team} onClick={() => void runAdminAction("tr-feature", { id: r.id, on: !r.featured_team, done: () => void reload() })}>
                      {r.featured_team ? "★ Highlighted on team" : "Highlight on team page"}
                    </button>
                  ) : null}
                  <button type="button" className={btn("ghost sm")} onClick={() => void runAdminAction("tr-reply", { id: r.id, reply: r.reply, done: () => void reload() })}>{r.reply ? "Edit reply" : "Reply"}</button>
                  {r.can_edit || content ? <button type="button" className={btn("ghost sm")} onClick={() => void openReviewEditor(r, () => void reload())}>Edit</button> : null}
                </div>
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

type Dispute = {
  id: string; order: string; order_id?: string; game?: string; client?: string; total: number; payment: string; order_status: string; reason: string; details: string; team?: string; booster?: string;
  at: string; status: string; thread?: string; resolution?: string; amount?: number | null; resolved_name?: string; resolved_at?: string; note?: string;
  /** 39: the order's refund (not cancelled) and whether this report's money is recorded as sent */
  refund?: "pending" | "done" | "failed" | null; settled?: boolean;
};
function Disputes() {
  const auth = useAuth();
  const qc = useQueryClient();
  const [st, setSt] = useState("open");
  const q = useQuery({ queryKey: ["tr-disputes", st], queryFn: () => T.disputesAdmin<Dispute[]>(st) });
  const reload = () => qc.refetchQueries({ queryKey: ["tr-disputes"] });
  const l = q.data;
  return (
    <>
      <form id="tr-dfilter" className="row tr-filter" onSubmit={(e) => { e.preventDefault(); setSt((e.currentTarget.elements.namedItem("status") as HTMLSelectElement).value); }}>
        <label htmlFor="tr-dst">Show</label>
        <select id="tr-dst" name="status" defaultValue={st}>{[["open", "Open"], ["resolved", "Resolved"], ["rejected", "Rejected"], ["all", "All"]].map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>
        <button className={btn("ghost sm")}>Show</button>
      </form>
      {q.error ? (
        <p className="err">{(q.error as Error).message}</p>
      ) : !l ? (
        <p className="muted" aria-busy="true">Loading…</p>
      ) : !l.length ? (
        <p className="muted">No problem reports here.</p>
      ) : (
        <ul className="tr-list">
          {l.map((d) => (
            <li key={d.id} className="tr-item card">
              <div className="tr-dh">
                <b>{d.order}</b> <span className="muted">{d.game || ""} · {d.client || ""} · {money(+d.total || 0)} · {d.payment} · {d.order_status.replace("_", " ")}</span>{" "}
                <span className="st-tag">{REASON[d.reason] || d.reason}</span>
              </div>
              <p dir="auto">{d.details}</p>
              <p className="muted small">Team: {d.team || "–"}{d.booster ? ` · Booster: ${d.booster}` : ""} · reported {when(d.at)}</p>
              {d.status === "open" ? (
                <div className="row">
                  {d.thread && can(auth, "chat") ? <Link className={btn("ghost sm")} href={routes.support("inbox", d.thread)}>Open the chat</Link> : null}
                  <button type="button" className={btn("primary sm")} onClick={() => void openResolve(d.id, +d.total || 0, can(auth, "payments"), () => void reload())}>Decide</button>
                </div>
              ) : (
                <p>
                  <b>{RES[d.resolution ?? ""] || d.status}</b>
                  {d.amount != null ? ` · ${money(+d.amount)}` : ""} · {d.resolved_name || ""} · {when(d.resolved_at)}
                  {d.note ? <><br /><span className="muted">{d.note}</span></> : null}
                </p>
              )}
              {d.status === "resolved" && (d.resolution === "full_refund" || d.resolution === "partial_refund") && d.order_id && can(auth, "payments") ? (
                <p>
                  {d.refund === "pending" || d.refund === "failed" ? (
                    <span className="muted">The money is not recorded as sent yet: </span>
                  ) : d.refund !== "done" && !d.settled && (d.payment === "paid" || (d.payment === "refunded" && d.resolution === "full_refund")) ? (
                    <button
                      type="button"
                      className={btn("primary sm")}
                      onClick={async () => {
                        const why = `Problem report decided: ${d.resolution === "partial_refund" ? "partial" : "full"} refund`;
                        const r = await run(() => refundRequest(d.order_id!, why, d.id));
                        if (r.ok) {
                          toast("Refund requested. Finish it in the Refunds tab");
                          await reload();
                        }
                      }}
                    >
                      Start the refund
                    </button>
                  ) : null}{" "}
                  <Link href={routes.trust("refunds")}>Refunds tab</Link>
                </p>
              ) : null}
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function Settings() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["tr-settings"], queryFn: () => trustSettings(supabase()) as unknown as Promise<{ review_hold?: boolean; review_days?: number; dispute_days?: number } | null> });
  if (!q.data && q.isLoading) return <p className="muted" aria-busy="true">Loading…</p>;
  const s = q.data ?? {};
  return (
    <form
      id="tr-set"
      className="sup-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
        if ((await run(() => T.trustSettingsSave({ review_hold: f.review_hold!.checked, review_days: +f.review_days!.value, dispute_days: +f.dispute_days!.value }), "Saved")).ok) await qc.refetchQueries({ queryKey: ["tr-settings"] });
      }}
    >
      <fieldset>
        <legend>Reviews</legend>
        <label className="ck"><input type="checkbox" name="review_hold" defaultChecked={!!s.review_hold} /> Hold new client reviews until an admin publishes them</label>
        <label>Clients can review an order for (days after it is completed)<input name="review_days" type="number" min={1} max={3650} defaultValue={s.review_days ?? 90} /></label>
      </fieldset>
      <fieldset>
        <legend>Problem reports</legend>
        <label>Clients can report a problem for (days after the order is completed)<input name="dispute_days" type="number" min={1} max={365} defaultValue={s.dispute_days ?? 14} /></label>
      </fieldset>
      <button className={btn("primary")}>Save</button>
    </form>
  );
}

type PaySet = Record<string, unknown> & { site_url?: string; paypal_on?: boolean; paypal_mode?: string; paypal_note?: string; crypto_on?: boolean; crypto_mode?: string; crypto_note?: string; manual_on?: boolean; manual_text?: string };
type PayRow = { at: string; order: string; client?: string; order_payment: string; provider: string; mode: string; status: string; amount: number; paid_amount?: number | null; ref?: string; txn?: string };
function Payments() {
  const qc = useQueryClient();
  const [f, setF] = useState({ q: "", status: "all" });
  const set = useQuery({ queryKey: ["tr-paysettings"], queryFn: () => P.paymentSettingsGet<PaySet>() });
  const list = useQuery({ queryKey: ["tr-payments", f.q, f.status], queryFn: () => P.paymentsAdmin<PayRow[]>(f.status, f.q) });
  const s = set.data;
  const mode = (name: string, v?: string) => (
    <select name={name} defaultValue={v}>
      <option value="sandbox">Test (no real money, only you and Payments admins see it)</option>
      <option value="live">Live (real money)</option>
    </select>
  );
  if (set.error) return <p className="err">{(set.error as Error).message}</p>;
  if (!s) return <p className="muted" aria-busy="true">Loading…</p>;
  const l = list.data;
  return (
    <>
      <form
        id="tr-pay"
        className="sup-form"
        onSubmit={async (e) => {
          e.preventDefault();
          const fm = e.currentTarget, x = Object.fromEntries(new FormData(fm)) as Record<string, string>, el = fm.elements as unknown as Record<string, HTMLInputElement>;
          if ((await run(() => P.paymentSettingsSave({ ...x, paypal_on: el.paypal_on!.checked, crypto_on: el.crypto_on!.checked, manual_on: el.manual_on!.checked }), "Payment settings saved")).ok)
            await qc.refetchQueries({ queryKey: ["tr-paysettings"] });
        }}
      >
        <fieldset>
          <legend>Your site address</legend>
          <label>Where clients come back after paying (your public site, starting with https://)<input name="site_url" defaultValue={s.site_url || ""} maxLength={300} placeholder="https://yourname.github.io/your-repo" inputMode="url" /></label>
        </fieldset>
        <fieldset>
          <legend>PayPal (PayPal balance and cards)</legend>
          <label className="ck"><input type="checkbox" name="paypal_on" defaultChecked={!!s.paypal_on} /> Offer PayPal</label>
          <label>Mode {mode("paypal_mode", s.paypal_mode)}</label>
          <label>Note under the button (optional)<input name="paypal_note" defaultValue={s.paypal_note || ""} maxLength={300} /></label>
        </fieldset>
        <fieldset>
          <legend>Crypto (NOWPayments)</legend>
          <label className="ck"><input type="checkbox" name="crypto_on" defaultChecked={!!s.crypto_on} /> Offer crypto</label>
          <label>Mode {mode("crypto_mode", s.crypto_mode)}</label>
          <label>Note under the button (optional)<input name="crypto_note" defaultValue={s.crypto_note || ""} maxLength={300} /></label>
        </fieldset>
        <fieldset>
          <legend>Pay by hand</legend>
          <label className="ck"><input type="checkbox" name="manual_on" defaultChecked={!!s.manual_on} /> Also show “pay by hand” instructions</label>
          <label>Instructions<textarea name="manual_text" rows={2} maxLength={600} defaultValue={s.manual_text || ""} /></label>
        </fieldset>
        <button className={btn("primary")}>Save payment settings</button>
      </form>
      <h2>Payment attempts</h2>
      <form
        id="tr-pfilter"
        className="row tr-filter"
        onSubmit={(e) => {
          e.preventDefault();
          const el = e.currentTarget.elements as unknown as Record<string, HTMLInputElement>;
          setF({ q: el.q!.value.trim(), status: el.status!.value });
        }}
      >
        <label className="sr-only" htmlFor="tr-pq">Order code or PayPal / NOWPayments reference</label>
        <input id="tr-pq" name="q" defaultValue={f.q} placeholder="Order code or provider reference" />
        <label className="sr-only" htmlFor="tr-pst">Status</label>
        <select id="tr-pst" name="status" defaultValue={f.status}>{[["all", "All"], ...Object.entries(PST)].map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select>
        <button className={btn("ghost sm")}>Show</button>
      </form>
      {list.error ? (
        <p className="err">{(list.error as Error).message}</p>
      ) : !l ? null : !l.length ? (
        <p className="muted">No payments yet.</p>
      ) : (
        <div className="tbl-wrap">
          <table className="tbl pay-tbl">
            <caption className="sr-only">Payment attempts</caption>
            <thead><tr><th scope="col">When</th><th scope="col">Order</th><th scope="col">Method</th><th scope="col">Status</th><th scope="col">Amount</th><th scope="col">Reference</th></tr></thead>
            <tbody>
              {l.map((p, i) => (
                <tr key={i}>
                  <td>{when(p.at)}</td>
                  <td><Link href={routes.track(p.order)}>{p.order}</Link><br /><small className="muted">{p.client || ""} · order {p.order_payment}</small></td>
                  <td>{p.provider === "paypal" ? "PayPal" : "Crypto"}{p.mode === "sandbox" ? <> <span className="st-tag">test</span></> : null}</td>
                  <td><span className={`st-tag pst-${p.status}`}>{PST[p.status] || p.status}</span></td>
                  <td>{money(+p.amount)}{p.paid_amount != null && +p.paid_amount !== +p.amount ? <><br /><small>received {money(+p.paid_amount)}</small></> : null}</td>
                  <td><small>{p.ref || "–"}{p.txn ? <><br />{p.txn}</> : null}</small></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
