"use client";
import Link from "next/link";
import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { RoleGate } from "@/features/auth/RoleGate";
import { useAuth } from "@/features/auth/store";
import { routes } from "@/lib/routes";
import { supabase } from "@/lib/supabase/client";
import { DOC_LABEL, identitySubmit, myIdentity } from "@/lib/supabase/rpc/identity";
import { uploadIdPhoto } from "@/lib/supabase/storage";

// 52: "Verify your identity". A new booster or seller sends photos of an ID and a selfie once; an admin answers.
export function VerifyPage() {
  return (
    <RoleGate path={routes.verify()} title="Verify your identity">
      <div className="wrap narrow verify">
        <h1>Verify your identity</h1>
        <Body />
      </div>
    </RoleGate>
  );
}

function Body() {
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const q = useQuery({ queryKey: ["my-identity", uid], queryFn: myIdentity, retry: false });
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
  const m = q.data;
  const seller = m.role === "seller";
  const next = (
    <Link className={btn("primary")} href={seller ? routes.sell() : routes.jobs()}>
      {seller ? "Go to my offers" : "Go to the jobs"}
    </Link>
  );
  if (m.state === "verified" || m.state === "exempt" || m.state === "off")
    return (
      <div data-verify={m.state}>
        <p>{m.state === "verified" ? "You are verified. Thank you!" : "You don't need to verify."}</p>
        {m.role ? next : null}
      </div>
    );
  if (!m.role)
    return <p data-verify="nobody">Only boosters and sellers verify their identity. There is nothing to do here.</p>;
  if (m.state === "pending")
    return (
      <p className="notice" role="status" data-verify="pending">
        We got your photos. An admin checks them and you get a message in the bell. The photos are deleted after the
        decision.
      </p>
    );
  return (
    <>
      {m.note ? (
        <p className="err" role="status">
          Message from the admin: {m.note}
        </p>
      ) : null}
      <Form uid={uid} onSent={() => q.refetch()} />
    </>
  );
}

function Photo({
  name,
  label,
  help,
  required,
  selfie,
}: {
  name: string;
  label: string;
  help?: string;
  required?: boolean;
  selfie?: boolean;
}) {
  const [url, setUrl] = useState("");
  useEffect(() => () => (url ? URL.revokeObjectURL(url) : undefined), [url]);
  return (
    <div>
      <label htmlFor={`v-${name}`}>{label}</label>
      {help ? (
        <p className="muted" id={`v-${name}-help`}>
          {help}
        </p>
      ) : null}
      <input
        id={`v-${name}`}
        name={name}
        type="file"
        accept="image/png,image/jpeg,image/webp"
        capture={selfie ? "user" : undefined}
        required={required}
        aria-describedby={help ? `v-${name}-help` : undefined}
        onChange={(e) => setUrl(e.target.files?.[0] ? URL.createObjectURL(e.target.files[0]) : "")}
      />
      {url ? (
        <div className="proof-grid">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={url} alt={`${label}: the photo you picked`} />
        </div>
      ) : null}
    </div>
  );
}

function Form({ uid, onSent }: { uid: string; onSent: () => Promise<unknown> }) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  return (
    <form
      className="card stack-f"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        const file = (k: string) => {
          const v = f.get(k);
          return v instanceof File && v.size ? v : null;
        };
        setBusy(true);
        setErr("");
        try {
          const docs: string[] = [];
          for (const k of ["front", "back"]) {
            const x = file(k);
            if (x) docs.push(await uploadIdPhoto(supabase(), x, uid, "doc"));
          }
          const s = file("selfie");
          if (!s) throw new Error("Add a selfie with your document in your hand.");
          await identitySubmit({
            name: String(f.get("name") ?? ""),
            country: String(f.get("country") ?? ""),
            docType: String(f.get("doc") ?? ""),
            docs,
            selfie: await uploadIdPhoto(supabase(), s, uid, "selfie"),
            adult: f.get("adult") === "on",
          });
          toast("Sent. An admin will check it.");
          await onSent();
        } catch (er) {
          setErr((er as Error).message);
        }
        setBusy(false);
      }}
    >
      <p>We check everybody who works or sells here, so clients can trust you. You do this once.</p>
      <label>
        Full name, as it is on the document
        <input name="name" required maxLength={120} autoComplete="name" />
      </label>
      <label>
        Country
        <input name="country" required maxLength={60} autoComplete="country-name" />
      </label>
      <label>
        Document
        <select name="doc" required defaultValue="id_card">
          {Object.entries(DOC_LABEL).map(([k, v]) => (
            <option key={k} value={k}>
              {v}
            </option>
          ))}
        </select>
      </label>
      <Photo name="front" label="Front of the document" help="All corners visible, no flash on the text." required />
      <Photo name="back" label="Back of the document (if it has one)" />
      <Photo
        name="selfie"
        label="Selfie with the document in your hand"
        help="Your face and the document must both be clear."
        required
        selfie
      />
      <label className="ck">
        <input type="checkbox" name="adult" required />
        <span>I am 18 or older, and this is my own document.</span>
      </label>
      <p className="muted">
        Only the owner and the admins who check members can open the photos. We delete them after the decision and keep
        your name, your country, the kind of document and the result.
      </p>
      <p className="err" role="alert">
        {err}
      </p>
      <button className={btn("primary")} disabled={busy}>
        {busy ? "Sending…" : "Send"}
      </button>
    </form>
  );
}
