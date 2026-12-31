"use client";
import Link from "next/link";
import { btn } from "@/components/ui/Button";
import { SafeHtml } from "@/components/system/SafeHtml";
import { routes } from "@/lib/routes";
import { useClientValue } from "@/lib/use-client";
import { pageBySlug, pagesOf } from "@/features/catalog/lib/catalog";
import { HiddenBadge } from "@/features/catalog/components/SectionHead";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton, ItemTools } from "@/features/admin/slots";

const longDate = (t: string | null | undefined, loc?: string[]) => new Date(t || Date.now()).toLocaleDateString(loc ?? "en-GB", { day: "numeric", month: "long", year: "numeric" });
/** The visitor's own date format once in the browser (legacy used the browser locale). */
function Updated({ at }: { at: string | null | undefined }) {
  const text = useClientValue(() => longDate(at, []), longDate(at));
  return <p className="muted small">Last updated {text}</p>;
}

/** Guarantee, terms and policy pages (legacy render.renderPage). Body is admin Markdown through SafeHtml. */
export function LegalPage({ seed, slug }: { seed: PageSeed; slug: string }) {
  const { v, ctx } = useView(seed);
  const row = pageBySlug(v.catalog, slug, ctx);
  if (!row)
    return (
      <div className="wrap empty page-nf">
        <h1>Page not found</h1>
        <p>This page doesn’t exist or isn’t public yet.</p>
        <Link className={btn("primary")} href={routes.home()}>
          Back to the store
        </Link>
      </div>
    );
  return (
    <article className={row.visible ? "wrap narrow legal-page" : "wrap narrow legal-page is-hidden"}>
      <p className="muted">
        <Link href={routes.home()}>Store</Link> › {row.data.title}
      </p>
      <h1>
        {row.data.title} <HiddenBadge row={row} />
      </h1>
      {ctx.admin ? (
        <p className="adm-note">
          {row.visible ? "" : "Visitors can’t see this page yet. Press Show to publish it. "}
          <ItemTools row={row} first last canReorder={false} />
        </p>
      ) : null}
      <SafeHtml markdown={row.data.body} />
      <Updated at={row.updated_at || row.created_at} />
    </article>
  );
}

/** The list of pages (legacy render.renderPages). Hidden pages are drafts only admins see. */
export function PagesList({ seed }: { seed: PageSeed }) {
  const { v, ctx } = useView(seed);
  const list = pagesOf(v.catalog, ctx);
  return (
    <div className="wrap narrow">
      <div className="sec-head">
        <div>
          <h1>Pages</h1>
          <p>Guarantee, terms and policies.{ctx.admin ? " Hidden pages are drafts only admins see." : ""}</p>
        </div>
        <AdminButton action="add" arg="page">
          + Add page
        </AdminButton>
      </div>
      <ul className="pages-list">
        {list.length ? (
          list.map((r) => (
            <li key={r.id} className={r.visible ? "" : "is-hidden"}>
              <Link href={routes.page(r.data.slug)}>{r.data.title}</Link> <HiddenBadge row={r} />
              {r.data.footer ? <small className="muted"> in footer</small> : null}
            </li>
          ))
        ) : (
          <li className="muted">No pages yet.</li>
        )}
      </ul>
    </div>
  );
}
