"use client";
import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { updatePassword } from "./actions";
import { useAuth } from "./store";

/** /reset/: the page the password-reset e-mail opens. Supabase signs the person in with the link (detectSessionInUrl),
 *  so a session here means a valid link; no session means it expired or was already used. */
export function ResetPage() {
  const router = useRouter();
  const ready = useAuth((s) => s.ready);
  const signed = useAuth((s) => !!s.session);
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);

  async function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    const p = String(f.get("password") ?? "");
    if (p !== String(f.get("again") ?? "")) return setMsg("The two passwords are not the same.");
    setBusy(true);
    setMsg("");
    try {
      await updatePassword(p);
      toast("Your password was changed.");
      router.push(routes.home());
    } catch (err) {
      setMsg((err as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (!ready) return <div className="wrap boot" aria-busy="true" aria-label="Loading" />;
  return (
    <div className="wrap narrow auth-page">
      <h1 className="sr-only">Reset your password</h1>
      {signed ? (
        <form className="dlg-form" onSubmit={submit}>
          <h2>Choose a new password</h2>
          <label>
            New password
            <input type="password" name="password" required minLength={8} autoComplete="new-password" autoFocus />
          </label>
          <label>
            New password again
            <input type="password" name="again" required minLength={8} autoComplete="new-password" />
          </label>
          <p className="muted">At least 8 characters.</p>
          <p className="err" role="alert">
            {msg}
          </p>
          <div className="row">
            <Button variant="primary" type="submit" disabled={busy}>
              {busy ? "Saving…" : "Save password"}
            </Button>
          </div>
        </form>
      ) : (
        <div className="dlg-form">
          <h2>This link doesn’t work any more</h2>
          <p className="muted">
            The reset link has expired or was already used. Ask for a new one on the sign-in page.
          </p>
          <div className="row">
            <Link className="btn p1" href={routes.login()}>
              Go to sign in
            </Link>
          </div>
        </div>
      )}
    </div>
  );
}
