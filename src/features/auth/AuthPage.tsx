"use client";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { currentAal, mfaFactors } from "./actions";
import { useAuth } from "./store";
import { AuthForm } from "./AuthForm";

/** /login, /signup and /two-factor: the sign-in dialog's form on its own page (the old #admin link opened the dialog). */
export function AuthPage({ mode }: { mode: "in" | "up" | "2fa" }) {
  const router = useRouter();
  const ready = useAuth((s) => s.ready);
  const signed = useAuth((s) => !!s.session);
  const [factor, setFactor] = useState<{ id: string } | null | undefined>(mode === "2fa" ? undefined : null);
  useEffect(() => {
    if (mode !== "2fa" || !ready) return;
    if (!signed) return void Promise.resolve().then(() => setFactor(null));
    void (async () => {
      const aal = await currentAal().catch(() => null);
      const f = (await mfaFactors().catch(() => [])).find((x) => x.status === "verified");
      setFactor(aal !== "aal2" && f ? { id: f.id } : null);
    })();
  }, [mode, ready, signed]);

  if (factor === undefined) return <div className="wrap boot" aria-busy="true" aria-label="Loading" />;
  return (
    <div className="wrap narrow auth-page">
      <h1 className="sr-only">
        {mode === "up" ? "Create account" : mode === "2fa" ? "Two-factor sign-in" : "Sign in"}
      </h1>
      {signed && !factor ? (
        <p className="muted">You’re signed in.</p>
      ) : (
        <AuthForm
          mode={mode === "up" ? "up" : "in"}
          factor={factor}
          onDone={(r) => {
            toast(r?.created ? "Welcome! Your account is ready." : "Signed in");
            router.push(routes.home());
          }}
        />
      )}
    </div>
  );
}
