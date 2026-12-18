"use client";
import { useRef, useState } from "react";
import { Button } from "@/components/ui/Button";
import { authToken } from "@/features/spam/turnstile";
import { mfaFactors, mfaVerify, requestPasswordReset, signIn, signUp } from "./actions";

type Factor = { id: string };
export type AuthResult = { created?: boolean; user?: unknown } | null;

/** Sign in / Create account / two-factor code (legacy admin.js openLogin). Used in the dialog and on /login. */
export function AuthForm({
  mode: initial = "in",
  factor: startFactor = null,
  onDone,
  onCancel,
}: {
  mode?: "in" | "up";
  factor?: Factor | null; // already signed in with a password: go straight to the 6-digit code
  onDone: (r: AuthResult) => void;
  onCancel?: () => void;
}) {
  const [mode, setMode] = useState<"in" | "up">(initial);
  const [factor, setFactor] = useState<Factor | null>(startFactor);
  const [msg, setMsg] = useState<{ text: string; ok?: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const [forgot, setForgot] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  const up = mode === "up";

  async function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    const v = (k: string) => String(f.get(k) ?? "");
    setBusy(true);
    setMsg(null);
    try {
      const captcha = await authToken(e.currentTarget);
      if (up) {
        const r = await signUp(
          v("email").trim(),
          v("password"),
          v("name").trim(),
          v("type"),
          v("discord").trim(),
          captcha,
        );
        if (r.signedIn) return onDone({ created: true });
        setMsg({ text: "Account created. Open the confirmation link we emailed you, then sign in.", ok: true });
        setMode("in");
        return;
      }
      const user = await signIn(v("email").trim(), v("password"), captcha);
      // Two-factor sign-in: if this account has an authenticator app, ask for the 6-digit code.
      const fac = (await mfaFactors().catch(() => [])).filter((x) => x.status === "verified");
      if (!fac.length || !fac[0]) return onDone({ user });
      setFactor(fac[0]);
    } catch (err) {
      setMsg({ text: (err as Error).message });
    } finally {
      setBusy(false);
    }
  }

  async function sendReset(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = e.currentTarget;
    setBusy(true);
    setMsg(null);
    try {
      await requestPasswordReset(String(new FormData(f).get("email") ?? "").trim(), await authToken(f));
      // the same answer whether or not the address has an account
      setMsg({
        text: "If that address has an account, we sent it a link to choose a new password. Check your inbox and spam.",
        ok: true,
      });
    } catch (err) {
      setMsg({ text: (err as Error).message });
    } finally {
      setBusy(false);
    }
  }

  async function verify(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!factor) return;
    setBusy(true);
    try {
      await mfaVerify(factor.id, String(new FormData(e.currentTarget).get("code") ?? ""));
      onDone({});
    } catch (err) {
      const m = (err as Error).message;
      setMsg({
        text: /invalid|expired|code/i.test(m) ? "That code is not right. Wait for the next code and try again." : m,
      });
    } finally {
      setBusy(false);
    }
  }

  if (factor)
    return (
      <form className="dlg-form" onSubmit={verify}>
        <h3>Two-factor sign-in</h3>
        <p className="muted">Open your authenticator app and type the 6-digit code for this site.</p>
        <label>
          Code
          <input
            name="code"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9 ]{6,7}"
            maxLength={7}
            required
            autoFocus
          />
        </label>
        <p className="err" role="alert">
          {msg?.text}
        </p>
        <div className="row">
          {/* stays signed in, without admin rights while the 2FA rule is on */}
          <Button onClick={() => onDone({})}>Not now</Button>
          <Button variant="primary" type="submit" disabled={busy}>
            {busy ? "Checking…" : "Verify"}
          </Button>
        </div>
      </form>
    );

  if (forgot)
    return (
      <form className="dlg-form" onSubmit={sendReset}>
        <h3>Forgot your password?</h3>
        <p className="muted">Type your email and we will send you a link to choose a new one.</p>
        <label>
          Email
          <input type="email" name="email" required autoComplete="username" autoFocus />
        </label>
        <p className={msg?.ok ? "err ok" : "err"} role="alert">
          {msg?.text}
        </p>
        <div className="row">
          <Button
            onClick={() => {
              setForgot(false);
              setMsg(null);
            }}
          >
            Back to sign in
          </Button>
          <Button variant="primary" type="submit" disabled={busy}>
            {busy ? "Sending…" : "Send reset link"}
          </Button>
        </div>
      </form>
    );

  return (
    <form ref={form} className="dlg-form" onSubmit={submit} key={mode}>
      <div className="seg auth-tabs" role="tablist">
        <button type="button" role="tab" aria-selected={!up} className={up ? "" : "on"} onClick={() => setMode("in")}>
          Sign in
        </button>
        <button type="button" role="tab" aria-selected={up} className={up ? "on" : ""} onClick={() => setMode("up")}>
          Create account
        </button>
      </div>
      <h3>{up ? "Create your account" : "Welcome back"}</h3>
      {up && (
        <>
          <label>
            Your name
            <input name="name" required maxLength={80} autoComplete="name" />
          </label>
          <label>
            Discord username (optional)
            <input name="discord" maxLength={80} autoComplete="off" />
          </label>
          <fieldset className="acct">
            <legend>I am</legend>
            <label>
              <input type="radio" name="type" value="client" defaultChecked /> A client. I want to order services
            </label>
            <label>
              <input type="radio" name="type" value="team" /> A booster or team. I want to join the marketplace
            </label>
          </fieldset>
        </>
      )}
      <label>
        Email
        <input type="email" name="email" required autoComplete="username" autoFocus />
      </label>
      <label>
        Password
        <input
          type="password"
          name="password"
          required
          minLength={up ? 8 : 1}
          autoComplete={up ? "new-password" : "current-password"}
        />
      </label>
      {!up && (
        <button
          type="button"
          className="link-btn"
          data-forgot
          onClick={() => {
            setForgot(true);
            setMsg(null);
          }}
        >
          Forgot your password?
        </button>
      )}
      <p className={msg?.ok ? "err ok" : "err"} role="alert">
        {msg?.text}
      </p>
      <div className="row">
        {onCancel && <Button onClick={onCancel}>Cancel</Button>}
        <Button variant="primary" type="submit" disabled={busy}>
          {busy ? (up ? "Creating…" : "Signing in…") : up ? "Create account" : "Sign in"}
        </Button>
      </div>
    </form>
  );
}
