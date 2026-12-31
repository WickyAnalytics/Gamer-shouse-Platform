"use client";
import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { isOwner } from "@/lib/access";
import { routes } from "@/lib/routes";
import { currentAal, mfaEnroll, mfaFactors, mfaUnenroll, mfaVerify } from "./actions";
import { AuthForm } from "./AuthForm";
import { RoleGate } from "./RoleGate";
import { useAuth } from "./store";
import { landing, nextParam, useMe } from "./use-me";

/** /two-factor/: everybody's own two-step sign-in (moved here from /roles/?tab=security): enter the code of this session,
 *  set up an authenticator app, or remove one. */
export function TwoFactorPage() {
  return (
    <RoleGate path={routes.twoFactor()} title="Two-step sign-in">
      <TwoFactor />
    </RoleGate>
  );
}

async function run<T>(fn: () => Promise<T>, ok?: string): Promise<T | undefined> {
  try {
    const v = await fn();
    if (ok) toast(ok);
    return v ?? undefined;
  } catch (e) {
    toast((e as Error).message || String(e), true);
    return undefined;
  }
}
const day = (t?: string) => (t ? new Date(t).toLocaleDateString([], { dateStyle: "medium" }) : "");

function TwoFactor() {
  const router = useRouter();
  const qc = useQueryClient();
  const me = useMe();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const needed = useAuth((s) => !!s.access.needs_mfa);
  const f = useQuery({ queryKey: ["mfa-factors", uid], queryFn: mfaFactors });
  const aal = useQuery({ queryKey: ["mfa-level", uid], queryFn: currentAal });
  const [enroll, setEnroll] = useState<Awaited<ReturnType<typeof mfaEnroll>> | null>(null);
  const [later, setLater] = useState(false);
  const reload = () =>
    Promise.all([qc.refetchQueries({ queryKey: ["mfa-factors"] }), qc.refetchQueries({ queryKey: ["mfa-level"] })]);
  /** back to the page that asked for the code */
  const goOn = async () => {
    await reload();
    if (nextParam()) router.replace(landing(nextParam()));
  };
  const verified = (f.data ?? []).filter((x) => x.status === "verified");

  if (f.isPending || aal.isPending) return <div className="wrap boot" aria-busy="true" aria-label="Loading" />;
  if (verified[0] && aal.data !== "aal2" && !later)
    return (
      <div className="wrap narrow auth-page">
        <h1 className="sr-only">Two-step sign-in</h1>
        <AuthForm
          factor={{ id: verified[0].id }}
          onDone={async () => {
            if ((await currentAal().catch(() => null)) !== "aal2") return setLater(true); // "Not now"
            toast("Signed in with a code");
            await goOn();
          }}
        />
      </div>
    );

  // The QR is an SVG picture from Supabase. An <img> never runs scripts inside an SVG, and we only accept an image data URL.
  const qr = enroll?.totp?.qr_code ?? "";
  const qrOk = /^data:image\/svg\+xml[;,]/i.test(qr);
  return (
    <section className="wrap narrow hub roles" aria-labelledby="mfa-h">
      <div className="hub-head">
        <div>
          <h1 id="mfa-h">Two-step sign-in</h1>
          <p className="muted">A second lock for your account: your password, then a code from your phone.</p>
        </div>
      </div>
      {f.error ? <p className="err">{(f.error as Error).message}</p> : null}
      <div className="card stack-f">
        <h2>Your authenticator app</h2>
        <p className="muted">
          Use an app like Google Authenticator, Microsoft Authenticator or 1Password. After setup, signing in asks for a
          6-digit code.
          {needed ? (
            <>
              {" "}
              <b>Owners, admins and team leaders need this.</b>
            </>
          ) : null}
        </p>
        <p>
          This session:{" "}
          {aal.data === "aal2" ? (
            <span className="badge s-completed">signed in with a code</span>
          ) : (
            <span className="badge s-pending">password only</span>
          )}
        </p>
        {verified.length ? (
          <>
            <ul className="plain-list">
              {verified.map((x) => (
                <li key={x.id}>
                  ✓ {x.friendly_name || "Authenticator"} <small className="muted">added {day(x.created_at)}</small>{" "}
                  <button
                    type="button"
                    className={btn("ghost sm") + " danger-b"}
                    onClick={async () => {
                      if (
                        !confirm(
                          "Remove this authenticator? While the two-factor rule is on you lose admin rights until you set up a new one.",
                        )
                      )
                        return;
                      await run(() => mfaUnenroll(x.id).then(() => true), "Removed");
                      await reload();
                    }}
                  >
                    Remove
                  </button>
                </li>
              ))}
            </ul>
            {aal.data !== "aal2" ? (
              <button type="button" className={btn("primary sm")} onClick={() => setLater(false)}>
                Enter a code now
              </button>
            ) : null}
          </>
        ) : enroll ? (
          <div className="mfa-setup">
            {qrOk ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img id="mfa-qr" src={qr} alt="QR code to scan with your authenticator app" width={180} height={180} />
            ) : null}
            <div>
              <p>
                1. Scan the QR code with your app, or type this key:{" "}
                <code className="mfa-secret">{enroll.totp?.secret || ""}</code>
              </p>
              <form
                id="ro-mfa"
                className="row l"
                onSubmit={async (e) => {
                  e.preventDefault();
                  const code = (e.currentTarget.elements.namedItem("code") as HTMLInputElement).value;
                  if (await run(() => mfaVerify(enroll.id, code).then(() => true), "Two-step sign-in is on")) {
                    setEnroll(null);
                    await goOn();
                  }
                }}
              >
                <label>
                  2. Type the 6-digit code
                  <input name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={7} required />
                </label>
                <button className={btn("primary sm")}>Turn on</button>
              </form>
            </div>
          </div>
        ) : (
          <button
            type="button"
            className={btn("primary sm")}
            onClick={async () => setEnroll((await run(() => mfaEnroll())) ?? null)}
          >
            Set up two-step sign-in
          </button>
        )}
      </div>
      {isOwner(me) ? (
        <p className="muted">
          The rule that makes admins and team leaders use a code is in{" "}
          <Link href={routes.roles("signin")}>Members → Sign-in rule</Link>.
        </p>
      ) : null}
    </section>
  );
}
