import Link from "next/link";
import { btn } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import type { IdentityState } from "@/lib/supabase/rpc/identity";

/** 52: tells a new booster or seller that they must verify first. Nothing for everybody else. */
export function IdentityNotice({ state, what }: { state?: IdentityState; what: string }) {
  if (state === "pending")
    return (
      <p className="notice" role="status" data-identity="pending">
        Your ID and selfie are being checked. You can {what} as soon as an admin approves them.
      </p>
    );
  if (state !== "none" && state !== "refused") return null;
  return (
    <div className="notice identity-notice" role="status" data-identity={state}>
      <p>
        <b>{state === "refused" ? "Your documents were not accepted." : "Verify your identity first."}</b> Send your ID
        and a selfie once; then you can {what}.
      </p>
      <Link className={btn("p1 sm")} href={routes.verify()}>
        {state === "refused" ? "Send them again" : "Verify now"}
      </Link>
    </div>
  );
}
