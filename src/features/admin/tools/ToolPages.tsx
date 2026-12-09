"use client";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth, can } from "@/features/auth/store";
import { useCtx } from "@/features/auth/use-ctx";
import { StaffGate } from "@/features/admin/StaffGate";
import { runAdminAction } from "@/features/admin/actions";
import { TsForm } from "@/features/hub/AdminPage";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { useStore } from "@/features/catalog/use-store";
import { routes } from "@/lib/routes";
import { turnstileStatus } from "@/lib/supabase/rpc/spam";

// Thin pages for the staff tools the old site opened as dialogs from the admin bar. Each page holds the same dialog.
const Shell = ({ title, text, children }: { title: string; text: string; children: React.ReactNode }) => (
  <section className="wrap hub">
    <div className="hub-head">
      <div>
        <h1>{title}</h1>
        <p className="muted">{text}</p>
      </div>
    </div>
    {children}
  </section>
);

export function CatalogImportPage() {
  const ctx = useCtx();
  return (
    <StaffGate ok={ctx.catalog} title="Import catalog" text="You need the Catalog permission.">
      <Shell title="Import catalog" text="Add a whole catalog file. You see a preview first; new items are added hidden.">
        <button className={btn("primary")} onClick={() => void runAdminAction("import-catalog")}>Choose a catalog file…</button>
      </Shell>
    </StaffGate>
  );
}

export function BulkEditPage() {
  const ctx = useCtx();
  const sp = useSearchParams();
  const st = useStore().data;
  const games = rowsOf({ items: st?.catalog.items ?? [] }, "game");
  const want = sp.get("game") ?? "";
  return (
    <StaffGate ok={ctx.catalog} title="Bulk edit" text="You need the Catalog permission.">
      <Shell title="Bulk edit" text="Edit every service of a game like a spreadsheet, then save once.">
        <ul className="plain-list">
          {games.map((g) => {
            const slug = String((g.data as { slug?: string }).slug ?? "");
            return (
              <li key={g.id}>
                <button className={btn(slug === want ? "primary sm" : "ghost sm")} onClick={() => void runAdminAction("grid", slug)}>
                  {String((g.data as { name?: string }).name ?? slug)}
                </button>
              </li>
            );
          })}
        </ul>
      </Shell>
    </StaffGate>
  );
}

export function ArrangeHomePage() {
  const ctx = useCtx();
  return (
    <StaffGate ok={ctx.admin} title="Arrange homepage" text="You need to be a storefront editor.">
      <Shell title="Arrange homepage" text="Choose which sections show on the homepage and in which order.">
        <button className={btn("primary")} onClick={() => void runAdminAction("home-sections")}>Arrange homepage…</button>{" "}
        <Link className={btn("ghost")} href={routes.home()}>See the homepage</Link>
      </Shell>
    </StaffGate>
  );
}

export function SpamPage() {
  const auth = useAuth();
  return (
    <StaffGate ok={auth.isPlatform || can(auth, "settings")} title="Spam protection" text="You need the Settings permission.">
      <Spam />
    </StaffGate>
  );
}
function Spam() {
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const q = useQuery({ queryKey: ["spam-status", uid], queryFn: () => turnstileStatus<Record<string, unknown>>() });
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    try {
      await fn();
      toast(ok);
      await qc.refetchQueries({ queryKey: ["spam-status", uid] });
      return true;
    } catch (e) {
      toast((e as Error).message, true);
      return false;
    }
  };
  return (
    <Shell title="Spam protection" text="Cloudflare Turnstile on orders, custom requests and the first chat message.">
      {q.error ? (
        <p className="err">{(q.error as Error).message}</p>
      ) : q.data ? (
        <TsForm ts={q.data as never} run={run} />
      ) : (
        <p className="muted">Loading…</p>
      )}
    </Shell>
  );
}
