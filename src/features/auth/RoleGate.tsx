"use client";
import Link from "next/link";
import { useEffect } from "react";
import { usePathname, useRouter } from "next/navigation";
import { btn } from "@/components/ui/Button";
import { canOpen, closedBecause, homeFor, labelOf, whoFor, workspaceOf } from "@/lib/access";
import { routes } from "@/lib/routes";
import { rememberWorkspace } from "@/lib/workspace";
import { useMe, useMeState } from "./use-me";
import { useAuth } from "./store";

const Quiet = () => <div className="wrap empty page-nf" aria-busy="true" />;

/**
 * The guard of every private page. It reads the access table (lib/access.ts), and `children` mount only after it says
 * yes, so no private request starts before that. It is for tidiness: the database checks every call again.
 * `path` is the page's own address, with ?tab= when the page has tabs.
 */
export function RoleGate({ path, title, children }: { path: string; title: string; children: React.ReactNode }) {
  const me = useMe();
  const state = useMeState();
  const uid = useAuth((s) => s.session?.user.id);
  const router = useRouter();
  const here = usePathname();
  const why = closedBecause(path, me);
  const open = state === "ready" && canOpen(path, me);
  const signIn = state === "ready" && why === "signed-out";
  const ws = open ? workspaceOf(path) : undefined;

  useEffect(() => {
    // without what follows # (it can hold a key or a one-time token)
    if (signIn) router.replace(routes.login(here + window.location.search));
  }, [signIn, router, here]);
  useEffect(() => {
    // My orders belongs to everybody, so opening it does not make it the first page of somebody who works here
    if (ws && ws !== "client") rememberWorkspace(uid, ws);
  }, [ws, uid]);

  if (open) return <>{children}</>;
  if (state === "failed")
    return (
      <div className="wrap empty page-nf" role="alert">
        <h1>{title}</h1>
        <p>We couldn’t check your account. Look at your connection and try again.</p>
        <button type="button" className={btn("primary")} onClick={() => location.reload()}>
          Try again
        </button>
      </div>
    );
  if (state === "loading" || signIn) return <Quiet />;
  const home = homeFor(me);
  return (
    <div className="wrap empty page-nf" data-closed={why}>
      <h1>{title}</h1>
      {why === "suspended" ? (
        <>
          <p>Your account is suspended, so this page is closed. You can still read your own orders.</p>
          <div className="row">
            <button type="button" className={btn("primary")} data-open-chat="human">
              Contact support
            </button>
            <Link className={btn("ghost")} href={routes.account()}>
              Go to My orders
            </Link>
          </div>
        </>
      ) : why === "two-factor" ? (
        <>
          <p>This page needs your two-factor code. Until you enter it, your team and admin rights are paused.</p>
          <Link className={btn("primary")} href={routes.twoFactor(path)}>
            Enter my code
          </Link>
        </>
      ) : (
        <>
          <p>{whoFor(path)}</p>
          <Link className={btn("primary")} href={home}>
            Go to {labelOf(home)}
          </Link>
        </>
      )}
    </div>
  );
}
