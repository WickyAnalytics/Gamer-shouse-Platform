"use client";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { routes } from "@/lib/routes";
import { toast } from "@/components/ui/Toast";
import { signOut } from "@/features/auth/actions";
import type { Ctx } from "@/features/auth/use-ctx";

/** My orders, staff pages by role, Sign out (legacy shell.accountLinks). */
export function AccountLinks({ ctx, onPick }: { ctx: Ctx; onPick?: () => void }) {
  const router = useRouter();
  return (
    <>
      <Link href={routes.account()} onClick={onPick}>
        My orders
      </Link>
      <Link href={routes.roles("security")} onClick={onPick}>
        Two-step sign-in
      </Link>
      {ctx.booster && (
        <>
          <Link href={routes.jobs()} onClick={onPick}>
            Jobs
          </Link>
          <Link href={routes.myProfile()} onClick={onPick}>
            My public profile
          </Link>
        </>
      )}
      {ctx.staff && (
        <>
          <Link href={routes.dashboard()} onClick={onPick}>
            Orders desk
          </Link>
          <Link href={routes.hub()} onClick={onPick}>
            Team hub
          </Link>
        </>
      )}
      {ctx.platform && (
        <Link href={routes.admin()} onClick={onPick}>
          Admin
        </Link>
      )}
      {ctx.support && (
        <Link href={routes.support()} onClick={onPick}>
          Support inbox
        </Link>
      )}
      {ctx.roles && (
        <Link href={routes.roles()} onClick={onPick}>
          Members
        </Link>
      )}
      <button
        type="button"
        onClick={async () => {
          onPick?.();
          await signOut();
          if (location.pathname.includes("/dashboard")) router.push(routes.home());
          toast("Signed out");
        }}
      >
        Sign out
      </button>
    </>
  );
}
