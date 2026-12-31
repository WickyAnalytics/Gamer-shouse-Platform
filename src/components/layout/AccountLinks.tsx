"use client";
import Link from "next/link";
import { routes } from "@/lib/routes";
import { menuOf } from "@/lib/access";
import { useSignOut } from "@/features/auth/use-sign-out";
import type { Ctx } from "@/features/auth/use-ctx";
import { WorkspaceSwitch } from "./WorkspaceSwitch";

/** The account menu: the workspace switcher, the links of that workspace, Sign out. */
export function AccountLinks({ ctx, onPick }: { ctx: Ctx; onPick?: () => void }) {
  const signOut = useSignOut();
  return (
    <>
      <WorkspaceSwitch ctx={ctx} onPick={onPick} />
      {ctx.ws
        ? menuOf(ctx.ws, ctx.me).map((l) => (
            <Link key={l.href} href={l.href} onClick={onPick}>
              {l.label}
            </Link>
          ))
        : null}
      <Link href={routes.twoFactor()} onClick={onPick}>
        Two-step sign-in
      </Link>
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
