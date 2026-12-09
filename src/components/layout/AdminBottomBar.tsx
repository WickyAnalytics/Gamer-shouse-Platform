"use client";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useQuery } from "@tanstack/react-query";
import { Button, buttonVariants } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { routes } from "@/lib/routes";
import { supabase } from "@/lib/supabase/client";
import { loadOrders } from "@/lib/supabase/table-reads";
import { can, needsMfa, useAuth } from "@/features/auth/store";
import { signOut } from "@/features/auth/actions";
import { useCtx } from "@/features/auth/use-ctx";
import { useStore } from "@/features/catalog/use-store";
import { runAdminAction, type AdminAction } from "@/features/admin/actions";

const ghost = buttonVariants({ variant: "ghost", size: "sm" });

/** The staff bar fixed at the bottom of the screen (legacy app.paintBar). Hiding links is only for tidiness: the database checks every action. */
export function AdminBottomBar() {
  const router = useRouter();
  const a = useAuth();
  const c = useCtx();
  const store = useStore().data;
  const signed = !!a.session;
  const email = a.session?.user.email ?? "";
  const needImport =
    signed &&
    !!a.role &&
    ["owner", "admin"].includes(a.role) &&
    store?.catalog.source === "empty" &&
    !store.catalog.teamMissing;
  const noAccess = signed && !c.staff && a.profile?.account_type === "team";
  const orders = useQuery({
    queryKey: ["orders", a.session?.user.id ?? ""],
    queryFn: () => loadOrders(supabase()),
    enabled: c.staff,
  });
  if (!(c.staff || needImport || noAccess)) return null;

  const out = async () => {
    await signOut();
    if (location.pathname.includes("/dashboard")) router.push(routes.home());
    toast("Signed out");
  };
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

  if (noAccess)
    return (
      <div id="admin-bar" className="admin-bar">
        <span>
          Signed in as <b>{email}</b>, your booster account is waiting. Ask the owner to add you to a team, then sign in
          again.
        </span>
        <Link className={ghost} href={routes.account()}>
          My orders
        </Link>
        {signOutBtn}
      </div>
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
  const trust = can(a, "content") || can(a, "orders") || can(a, "payments") || can(a, "chat") || a.access.team_leader;
  return (
    <div id="admin-bar" className="admin-bar">
      <span>{c.admin ? "✎ Editing mode" : `Signed in as ${a.name || "staff"}`}</span>
      <Link className={buttonVariants({ variant: "primary", size: "sm" })} href={routes.dashboard()}>
        Orders{n ? <i className="count"> {n}</i> : null}
      </Link>
      {c.admin && (
        <>
          {act("edit-site", "Site & icons")}
          {act("add-game", "+ Game")}
          {c.catalog && act("import-catalog", "Import catalog")}
          {act("teams", "Teams")}
          {act("discounts", "Discounts")}
          {act("team", "Discord & members")}
          {act("home-sections", "Arrange homepage")}
          <Link className={ghost} href={routes.design()}>
            Design system
          </Link>
        </>
      )}
      {c.support && (
        <Link className={ghost} href={routes.support()}>
          Support inbox
        </Link>
      )}
      {trust && (
        <Link className={ghost} href={routes.trust()}>
          Reviews &amp; problems
        </Link>
      )}
      {c.admin && (
        <Link className={ghost} href={routes.pages()}>
          Pages
        </Link>
      )}
      {can(a, "payments") && (
        <Link className={ghost} href={routes.trust("payments")}>
          Payments
        </Link>
      )}
      {c.roles && (
        <Link className={ghost} href={routes.roles()}>
          Team &amp; roles
        </Link>
      )}
      {needsMfa(a) && (
        <Link
          className={`${ghost} warn-b`}
          href={routes.roles("security")}
          title="Your admin rights are paused until you sign in with your authenticator code"
        >
          2FA needed
        </Link>
      )}
      {signOutBtn}
    </div>
  );
}
