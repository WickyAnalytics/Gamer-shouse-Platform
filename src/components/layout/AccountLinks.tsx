"use client";
import Link from "next/link";
import { routes } from "@/lib/routes";
import { canOpen } from "@/lib/access";
import { useSignOut } from "@/features/auth/use-sign-out";
import type { Ctx } from "@/features/auth/use-ctx";

/** My orders, staff pages by role, Sign out (legacy shell.accountLinks). */
export function AccountLinks({ ctx, onPick }: { ctx: Ctx; onPick?: () => void }) {
  const signOut = useSignOut();
  const may = (path: string) => canOpen(path, ctx.me);
  return (
    <>
      <Link href={routes.account()} onClick={onPick}>
        My orders
      </Link>
      <Link href={routes.twoFactor()} onClick={onPick}>
        Two-step sign-in
      </Link>
      {may(routes.jobs()) && (
        <Link href={routes.jobs()} onClick={onPick}>
          Jobs
        </Link>
      )}
      {may(routes.myProfile()) && (
        <Link href={routes.myProfile()} onClick={onPick}>
          My public profile
        </Link>
      )}
      {may(routes.dashboard()) && (
        <Link href={routes.dashboard()} onClick={onPick}>
          Orders desk
        </Link>
      )}
      {may(routes.hub()) && (
        <Link href={routes.hub()} onClick={onPick}>
          Team hub
        </Link>
      )}
      {may(routes.admin()) && (
        <Link href={routes.admin()} onClick={onPick}>
          Admin
        </Link>
      )}
      {may(routes.support()) && (
        <Link href={routes.support()} onClick={onPick}>
          Support inbox
        </Link>
      )}
      {may(routes.roles()) && (
        <Link href={routes.roles()} onClick={onPick}>
          Members
        </Link>
      )}
      <button
        type="button"
        onClick={async () => {
          onPick?.();
          await signOut();
        }}
      >
        Sign out
      </button>
    </>
  );
}
