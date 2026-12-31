"use client";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "./store";
import { landing, nextParam, useMeState } from "./use-me";
import { AuthForm } from "./AuthForm";

/** /login and /signup: the sign-in dialog's form on its own page. Afterwards everybody goes to their own first page, or
 *  back to the page that asked them to sign in (?next=). The dialog, unlike this page, never leaves the page it is on. */
export function AuthPage({ mode }: { mode: "in" | "up" }) {
  const router = useRouter();
  const ready = useAuth((s) => s.ready);
  const signed = useAuth((s) => !!s.session);
  const state = useMeState();
  // Decided once, on arrival. Signing in here must not take the form away: it may still ask for the two-factor code.
  const [arrived, setArrived] = useState<"signed" | "guest" | null>(null);
  if (ready && !arrived) setArrived(signed ? "signed" : "guest");
  const forward = arrived === "signed" && signed && state !== "loading";
  useEffect(() => {
    if (forward) router.replace(landing(nextParam()));
  }, [forward, router]);

  if (arrived === "signed" && signed) return <div className="wrap boot" aria-busy="true" aria-label="Loading" />;
  return (
    <div className="wrap narrow auth-page">
      <h1 className="sr-only">{mode === "up" ? "Create account" : "Sign in"}</h1>
      <AuthForm
        mode={mode}
        onDone={(r) => {
          toast(r?.created ? "Welcome! Your account is ready." : "Signed in");
          router.replace(landing(nextParam()));
        }}
      />
    </div>
  );
}
