"use client";
import { btn } from "@/components/ui/Button";
import { useAuth } from "@/features/auth/store";
import { useUi } from "@/lib/ui-store";
import { useRouter } from "next/navigation";
import { useEffect } from "react";
import { routes } from "@/lib/routes";

/** Old links to the Orders desk and the Team hub: a booster's work is in /jobs/ now (47). */
export function ToJobs() {
  const router = useRouter();
  useEffect(() => router.replace(routes.jobs()), [router]);
  return <div className="wrap empty page-nf" aria-busy="true" />;
}

/** The "Staff only" page for people who may not see a staff screen (legacy page-nf). Hiding is only for tidiness:
 *  the database checks every call. While sign-in is still loading it shows nothing. */
export function StaffGate({
  ok,
  title = "Staff only",
  text,
  signedOutText,
  children,
}: {
  ok: boolean;
  title?: string;
  text?: string;
  signedOutText?: string;
  children: React.ReactNode;
}) {
  const ready = useAuth((s) => s.ready);
  const role = useAuth((s) => s.role);
  const signed = useAuth((s) => !!s.session);
  const openLogin = useUi((s) => s.openLogin);
  if (ok) return <>{children}</>;
  // the role arrives a moment after the session; don't flash "Staff only" meanwhile
  if (
    !ready ||
    (signed &&
      role === null &&
      !useAuth.getState().memberships.length &&
      !useAuth.getState().isPlatform &&
      useAuth.getState().team === null)
  )
    return <div className="wrap empty page-nf" aria-busy="true" />;
  return (
    <div className="wrap empty page-nf">
      <h1>{title}</h1>
      <p>
        {signed
          ? (text ?? "This account is not a member of this team.")
          : (signedOutText ?? "Sign in to see and manage orders.")}
      </p>
      {signed ? null : (
        <button className={btn("primary")} onClick={() => void openLogin("in")}>
          Sign in
        </button>
      )}
    </div>
  );
}
