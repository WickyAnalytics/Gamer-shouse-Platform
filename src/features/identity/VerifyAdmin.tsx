"use client";
/* eslint-disable @next/next/no-img-element -- private photos behind short-lived links */
import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { fmt } from "@/features/orders/types";
import { supabase } from "@/lib/supabase/client";
import {
  DOC_LABEL,
  identityAsk,
  identityDecide,
  identityList,
  identityOpen,
  identityRequire,
  type IdentityRow,
} from "@/lib/supabase/rpc/identity";
import { deleteIdPhotos, idPhotoUrl } from "@/lib/supabase/storage";

// 52: Members → Verification. The owner and Members admins look at the ID and the selfie and decide. The photos are deleted right
// after the decision; what is left behind (a closed tab, a lost connection) is deleted the next time somebody opens this page.
export function VerifyAdmin() {
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const q = useQuery({ queryKey: ["identity-list", uid], queryFn: identityList, retry: false });
  const left = q.data?.files_left;
  useEffect(() => {
    if (left?.length) void deleteIdPhotos(supabase(), left);
  }, [left]);
  if (q.isError)
    return (
      <p className="err" role="alert">
        {q.error.message}
      </p>
    );
  if (!q.data)
    return (
      <p className="muted" aria-busy="true">
        Loading…
      </p>
    );
  const d = q.data;
  const act = async (fn: () => Promise<unknown>, ok: string) => {
    try {
      await fn();
      toast(ok);
    } catch (e) {
      toast((e as Error).message, true);
    }
    await q.refetch();
  };
  return (
    <div className="verify-admin">
      <p className="muted">
        New boosters and sellers send an ID and a selfie before their first job or offer. The photos are deleted when
        you decide.
      </p>
      {d.can_switch ? (
        <label className="ck">
          <input
            type="checkbox"
            checked={d.required}
            onChange={(e) => {
              const on = e.target.checked;
              if (!on && !confirm("Switch the identity check off? Everybody can take jobs and sell without it."))
                return;
              void act(() => identityRequire(on), on ? "The identity check is on" : "The identity check is off");
            }}
          />
          <span>New boosters and sellers must verify</span>
        </label>
      ) : null}
      {!d.required ? <p className="notice">The identity check is off: nobody has to verify now.</p> : null}
      <h2 className="h3">To check ({d.pending.length})</h2>
      {d.pending.length ? (
        d.pending.map((r) => <Check key={r.user_id} r={r} reload={() => q.refetch()} />)
      ) : (
        <p className="muted">Nobody is waiting.</p>
      )}
      <h2 className="h3">Not verified yet ({d.missing.length})</h2>
      {d.missing.length ? (
        <ul>
          {d.missing.map((r) => (
            <li key={r.user_id} data-identity-missing={r.user_id}>
              <b>{r.name}</b>{" "}
              <span className="muted">
                {r.email} · {r.role}
              </span>
              {r.status === "refused" ? <> · refused: {r.note}</> : r.note ? <> · asked: {r.note}</> : null}
            </li>
          ))}
        </ul>
      ) : (
        <p className="muted">Everybody has sent their documents or is exempt.</p>
      )}
      <h2 className="h3">Verified and exempt ({d.done.length})</h2>
      <div className="tbl-wrap" tabIndex={0} role="region" aria-label="Verified and exempt">
        <table className="tbl">
          <thead>
            <tr>
              {["Person", "Result", "Name and document", "Decided"].map((h) => (
                <th key={h} scope="col">
                  {h}
                </th>
              ))}
              <th scope="col">
                <span className="sr-only">Actions</span>
              </th>
            </tr>
          </thead>
          <tbody>
            {d.done.map((r) => (
              <tr key={r.user_id} data-identity-done={r.user_id}>
                <td>
                  {r.name} <small className="muted">{r.email}</small>
                </td>
                <td>{r.status === "verified" ? "Verified" : "Exempt"}</td>
                <td>
                  {r.real_name ? `${r.real_name} · ${r.country} · ${r.doc_type ? DOC_LABEL[r.doc_type] : ""}` : "–"}
                </td>
                <td>{r.decided_at ? `${fmt(r.decided_at)} · ${r.by ?? ""}` : "–"}</td>
                <td>
                  {r.own || !r.role ? null : (
                    <button
                      type="button"
                      className={btn("ghost sm")}
                      aria-label={`Ask ${r.name} to verify`}
                      onClick={() => {
                        const why = window.prompt(
                          `Why should ${r.name} verify now? They read this, and take no new jobs until you approve them.`,
                        );
                        if (why !== null) void act(() => identityAsk(r.user_id, why), "They were asked to verify");
                      }}
                    >
                      Ask to verify
                    </button>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function Check({ r, reload }: { r: IdentityRow; reload: () => Promise<unknown> }) {
  const [shots, setShots] = useState<Array<{ label: string; url: string | null }> | null>(null);
  const [busy, setBusy] = useState(false);
  const run = async (fn: () => Promise<void>) => {
    setBusy(true);
    try {
      await fn();
    } catch (e) {
      toast((e as Error).message, true);
      await reload();
    }
    setBusy(false);
  };
  const open = () =>
    run(async () => {
      const p = await identityOpen(r.user_id);
      const all = [
        ...p.docs.map((x, i) => [i ? "Back of the document" : "Front of the document", x] as const),
        ["Selfie", p.selfie] as const,
      ];
      setShots(await Promise.all(all.map(async ([label, x]) => ({ label, url: await idPhotoUrl(supabase(), x) }))));
    });
  const decide = (ok: boolean, note?: string) =>
    run(async () => {
      const paths = await identityDecide(r.user_id, ok, note);
      const gone = await deleteIdPhotos(supabase(), paths).catch(() => false);
      toast(
        `${r.name} is ${ok ? "verified" : "refused"}. ${gone ? "The photos are deleted." : "The photos will be deleted when this page opens again."}`,
      );
      await reload();
    });
  return (
    <article className="ah-panel verify-card" data-identity={r.user_id} aria-label={`Check ${r.name}`}>
      <h3>
        {r.real_name} <small className="muted">· {r.name}</small>
      </h3>
      <p className="muted">
        {r.role} · {r.email} · {r.country} · {r.doc_type ? DOC_LABEL[r.doc_type] : ""} · sent {fmt(r.submitted_at)}
      </p>
      {r.own ? (
        <p className="job-why">These are your own documents: another admin checks them.</p>
      ) : !shots ? (
        <button type="button" className={btn("primary sm")} disabled={busy} onClick={() => void open()}>
          Open photos
        </button>
      ) : (
        <>
          <div className="proof-grid">
            {shots.map((s) => (
              <figure key={s.label}>
                {s.url ? (
                  <a href={s.url} target="_blank" rel="noopener noreferrer" title="Open full size">
                    <img src={s.url} alt={s.label} />
                  </a>
                ) : (
                  <span className="muted">Can’t open</span>
                )}
                <figcaption className="muted">{s.label}</figcaption>
              </figure>
            ))}
          </div>
          <p className="muted">
            Check: the face is the same on both, the name matches, the person is 18 or older, and the document is not
            expired.
          </p>
          <div className="row l">
            <button
              type="button"
              className={btn("primary sm")}
              disabled={busy}
              onClick={() => confirm(`Approve ${r.real_name}? The photos are deleted now.`) && void decide(true)}
            >
              Approve
            </button>
            <button
              type="button"
              className={btn("ghost sm")}
              disabled={busy}
              onClick={() => {
                const why = window.prompt(
                  "What is wrong with the photos? The person reads this and can send new ones.",
                );
                if (why !== null) void decide(false, why);
              }}
            >
              Refuse
            </button>
          </div>
        </>
      )}
    </article>
  );
}
