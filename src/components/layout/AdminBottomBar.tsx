"use client";
import { ordersQuery } from "@/features/orders/api";
import Link from "next/link";
import { useQuery } from "@tanstack/react-query";
import { Button, buttonVariants } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import { canOpen, has, menuOf, onlyLeads, toolsOf } from "@/lib/access";
import { useAuth } from "@/features/auth/store";
import { useSignOut } from "@/features/auth/use-sign-out";
import { useCtx } from "@/features/auth/use-ctx";
import { useStore } from "@/features/catalog/use-store";
import { runAdminAction, type AdminAction } from "@/features/admin/actions";

const ghost = buttonVariants({ variant: "ghost", size: "sm" });

/** The staff bar fixed at the bottom of the screen, in the Staff workspace only. Its links and buttons come from the access
 *  table (lib/access.ts). Hiding them is only for tidiness: the database checks every action. */
export function AdminBottomBar() {
  const out = useSignOut();
  const a = useAuth();
  const c = useCtx();
  const store = useStore().data;
  const may = (path: string) => canOpen(path, c.me);
  const email = a.session?.user.email ?? "";
  const needImport = has(c.me, "catalog") && store?.catalog.source === "empty" && !store.catalog.teamMissing;
  // a team leader without an order permission reads no order rows (48), so there is nothing to count
  const desk = may(routes.dashboard()) && !onlyLeads(c.me) && c.ws === "staff";
  const orders = useQuery(ordersQuery(a.session?.user.id ?? "", desk));
  // somebody whose rights are paused still gets the way to enter the code
  const paused = !!c.me.mfaPending;
  if (!((c.staff && c.ws === "staff") || paused)) return null;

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
  return (
    <div id="admin-bar" className="admin-bar">
      <span>{c.admin ? "✎ Editing mode" : `Signed in as ${a.name || "staff"}`}</span>
      {c.ws === "staff"
        ? menuOf("staff", c.me).map((l) => (
            <Link
              key={l.href}
              className={l.href === routes.dashboard() ? buttonVariants({ variant: "primary", size: "sm" }) : ghost}
              href={l.href}
            >
              {l.label}
              {l.href === routes.dashboard() && n ? <i className="count"> {n}</i> : null}
            </Link>
          ))
        : null}
      {store?.catalog.source === "db" && c.ws === "staff" ? toolsOf(c.me).map((t) => act(t.key, t.label)) : null}
      {c.admin && (
        <Link className={ghost} href={routes.pages()}>
          Pages
        </Link>
      )}
      {c.admin && may(routes.design()) && (
        <Link className={ghost} href={routes.design()}>
          Design system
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
