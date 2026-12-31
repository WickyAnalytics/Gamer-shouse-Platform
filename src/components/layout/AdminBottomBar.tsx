"use client";
import { ordersQuery } from "@/features/orders/api";
import Link from "next/link";
import { useQuery } from "@tanstack/react-query";
import { Button, buttonVariants } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import { canOpen, has, tabsOf } from "@/lib/access";
import { useAuth } from "@/features/auth/store";
import { useSignOut } from "@/features/auth/use-sign-out";
import { useCtx } from "@/features/auth/use-ctx";
import { useStore } from "@/features/catalog/use-store";
import { runAdminAction, type AdminAction } from "@/features/admin/actions";

const ghost = buttonVariants({ variant: "ghost", size: "sm" });

/** The staff bar fixed at the bottom of the screen (legacy app.paintBar). Hiding links is only for tidiness: the database checks every action. */
export function AdminBottomBar() {
  const out = useSignOut();
  const a = useAuth();
  const c = useCtx();
  const store = useStore().data;
  const may = (path: string) => canOpen(path, c.me);
  const email = a.session?.user.email ?? "";
  const needImport = has(c.me, "catalog") && store?.catalog.source === "empty" && !store.catalog.teamMissing;
  const desk = may(routes.dashboard());
  const orders = useQuery(ordersQuery(a.session?.user.id ?? "", desk));
  // somebody whose rights are paused still gets the way to enter the code
  const paused = !!c.me.mfaPending;
  if (!(c.staff || paused)) return null;

  const act = (k: AdminAction, label: string, primary = false) => (
    <Button key={k} variant={primary ? "primary" : "ghost"} size="sm" onClick={() => void runAdminAction(k)}>
      {label}
    </Button>
  );
  const signOutBtn = (
    <Button variant="ghost" size="sm" onClick={out}>
      Sign out
    </Button>
  );

  if (needImport)
    return (
      <div id="admin-bar" className="admin-bar">
        <span>
          Signed in as <b>{email}</b>. Your catalog is empty.
        </span>
        {act("import-starter", "Import starter content", true)}
        {signOutBtn}
      </div>
    );

  const n = (orders.data ?? []).filter((o) => !o.archived && o.status === "pending").length;
  const trust = tabsOf("/trust/", c.me).find((t) => t === "reviews" || t === "disputes");
  return (
    <div id="admin-bar" className="admin-bar">
      <span>{c.admin ? "✎ Editing mode" : `Signed in as ${a.name || "staff"}`}</span>
      {desk && (
        <Link className={buttonVariants({ variant: "primary", size: "sm" })} href={routes.dashboard()}>
          Orders{n ? <i className="count"> {n}</i> : null}
        </Link>
      )}
      {c.admin && (
        <>
          {act("edit-site", "Site & icons")}
          {act("add-game", "+ Game")}
          {c.catalog && act("import-catalog", "Import catalog")}
          {act("teams", "Teams")}
          {act("discounts", "Discounts")}
          {act("team", "Discord & members")}
          {act("home-sections", "Arrange homepage")}
          {may(routes.design()) && (
            <Link className={ghost} href={routes.design()}>
              Design system
            </Link>
          )}
        </>
      )}
      {may(routes.support()) && (
        <Link className={ghost} href={routes.support()}>
          Support inbox
        </Link>
      )}
      {trust && (
        <Link className={ghost} href={routes.trust(trust)}>
          Reviews &amp; problems
        </Link>
      )}
      {c.admin && (
        <Link className={ghost} href={routes.pages()}>
          Pages
        </Link>
      )}
      {may(routes.trust("payments")) && (
        <Link className={ghost} href={routes.trust("payments")}>
          Payments
        </Link>
      )}
      {may(routes.roles()) && (
        <Link className={ghost} href={routes.roles()}>
          Members
        </Link>
      )}
      {paused && (
        <Link
          className={`${ghost} warn-b`}
          href={routes.twoFactor()}
          title="Your admin rights are paused until you sign in with your authenticator code"
        >
          2FA needed
        </Link>
      )}
      {signOutBtn}
    </div>
  );
}
