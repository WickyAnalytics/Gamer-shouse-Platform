"use client";
import { safeUrl } from "@/lib/url";
import { useCurrency } from "@/features/cart/currency";
import { gamesOf } from "@/features/catalog/lib/catalog";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton } from "@/features/admin/slots";
import { useAuth, can } from "@/features/auth/store";
import { HOME_SECTIONS, sectionsFor } from "./lib/sections";

export type HubPageName = "home" | "boosting" | "games";

/** What every hub page (home, Boosting, All games) reads. Each page imports only its own sections, so a page's
 *  JavaScript holds only what it shows (Stage 7: home was over the bundle budget when all three shared one module). */
export function useHub(seed: PageSeed) {
  const { v, ctx } = useView(seed);
  const a = useAuth();
  const st = v.catalog,
    s = st.site.data,
    games = gamesOf(st, ctx),
    cur = useCurrency(s),
    discord = safeUrl(s.discord);
  const runsAdmin =
    ctx.signed &&
    st.source === "db" &&
    (ctx.catalog || !!a.access.team_leader || ["owner", "admin"].includes(a.role ?? "") || can(a, "catalog"));
  return { v, ctx, st, s, games, cur, discord, runsAdmin };
}

/** The sections of one page, in the admin's order (Arrange homepage). Hidden ones show a note to admins only. */
export function HubSections({
  page,
  s,
  admin,
  map,
}: {
  page: HubPageName;
  s: { home_sections?: unknown };
  admin: boolean;
  map: Record<string, () => React.ReactNode>;
}) {
  return (
    <>
      {sectionsFor(s, page).map(({ k, on }) =>
        on ? (
          <Fragment key={k}>{map[k]?.()}</Fragment>
        ) : admin ? (
          <div key={k} className="wrap sec-off">
            <span className="badge-hidden">Hidden section</span> {HOME_SECTIONS.find((x) => x[0] === k)?.[1]}{" "}
            <AdminButton action="home-sections">Arrange homepage</AdminButton>
          </div>
        ) : null,
      )}
    </>
  );
}
const Fragment = ({ children }: { children: React.ReactNode }) => <>{children}</>;

/** A hub page's top banner, in the colour of its world. */
export function HubHead({
  world,
  tag,
  title,
  lead,
  children,
}: {
  world: "p1" | "p2" | "house";
  tag: string;
  title: string;
  lead: string;
  children?: React.ReactNode;
}) {
  return (
    <section className={`hub-head ah-screen is-${world}`}>
      <div className="wrap">
        <span className={world === "house" ? "ah-px" : `ah-px is-${world}`}>{tag}</span>
        <h1 className="ah-display">{title}</h1>
        <p className="ah-lead">{lead}</p>
        {children ? <div className="hub-cta">{children}</div> : null}
      </div>
    </section>
  );
}
