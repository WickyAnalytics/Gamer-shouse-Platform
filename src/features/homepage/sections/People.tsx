"use client";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { Avatar } from "@/components/ui/Avatar";
import { accClass, accSummaryClass } from "@/components/ui/Accordion";
import { cn } from "@/lib/cn";
import { AdminIcon } from "@/components/ui/Media";
import { RatingStars } from "@/components/ui/RatingStars";
import { openApply } from "@/features/account/ApplyDialog";
import { useUi } from "@/lib/ui-store";
import { mediaUrl } from "@/lib/url";
import { canOpen } from "@/lib/access";
import { routes } from "@/lib/routes";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { TeamBadge } from "@/features/catalog/components/GameArt";
import { HiddenBadge, SectionHead } from "@/features/catalog/components/SectionHead";
import { AdminButton, ItemTools } from "@/features/admin/slots";
import { ReviewCard } from "@/features/trust/ReviewCard";
import type { BoosterCard, ReviewsPublic } from "@/features/trust/types";
import type { Catalog, SiteData, ViewCtx } from "@/features/catalog/types";
import type { ListedTeam } from "@/lib/supabase/table-reads";
import type { Ctx } from "@/features/auth/use-ctx";
import { useMe } from "@/features/auth/use-me";

type St = Pick<Catalog, "items">;
const shown = <K extends "member" | "review" | "faq">(st: St, ctx: ViewCtx, kind: K) => rowsOf(st, kind).filter((r) => (r as { visible: boolean }).visible || ctx.admin);

type TeamLike = Pick<ListedTeam, "slug" | "name" | "tagline" | "games" | "listed"> & { id?: string; logo?: string | null; is_host?: boolean | null };
export const TeamLogo = ({ t, className }: { t: { logo?: string | null; name: string }; className: string }) =>
  t.logo ? <AdminIcon value={t.logo} className={className} /> : <TeamBadge name={t.name} className={className} />;

/** Edit / Discord & members / Delete on a team, for editors (legacy teamTools). */
export function TeamTools({ t, isStatic = false }: { t: TeamLike; isStatic?: boolean }) {
  return (
    <div className={isStatic ? "adm adm-tools static" : "adm adm-tools"} data-tid={t.id}>
      <AdminButton action="edit-team" arg={t.id} className="">
        Edit
      </AdminButton>
      <AdminButton action="team-settings" arg={t.id} className="">
        Discord &amp; members
      </AdminButton>
      {t.is_host ? null : (
        <AdminButton action="del-team" arg={t.id} className="danger">
          Delete
        </AdminButton>
      )}
    </div>
  );
}

export function TeamCard({ t, admin }: { t: TeamLike; admin: boolean }) {
  return (
    <article className={t.listed ? "team-card" : "team-card is-hidden"} data-tid={t.id}>
      <Link className="tc-link" href={routes.team(t.slug)}>
        <div className="tc-top">
          <TeamLogo t={t} className="tc-logo" />
          <div>
            <h3>
              {t.name} {t.listed ? null : <span className="badge-hidden">Hidden</span>}
            </h3>
            {t.tagline ? <p className="muted">{t.tagline}</p> : null}
          </div>
        </div>
        <p className="chips">{(t.games || []).length ? (t.games || []).slice(0, 6).map((g, i) => <span key={i}>{g}</span>) : <span>All games</span>}</p>
      </Link>
      {admin && <TeamTools t={t} />}
    </article>
  );
}

function Teams({ teams, admin }: { teams: TeamLike[]; admin: boolean }) {
  const list = teams.filter((t) => t.listed || admin);
  if (!list.length && !admin) return null;
  return (
    <section id="teams">
      <div className="wrap">
        <SectionHead title="Choose a team" sub="Every team has its own boosters. Pick one when you order, or let the owner choose for you.">
          {admin ? (
            <span>
              <AdminButton action="add-team">+ Add team</AdminButton>
              <AdminButton action="teams">Manage teams</AdminButton>
            </span>
          ) : null}
        </SectionHead>
        <div className="team-cards">
          {list.map((t) => (
            <TeamCard key={t.slug} t={t} admin={admin} />
          ))}
        </div>
      </div>
    </section>
  );
}

function Boosters({ boosters }: { boosters: BoosterCard[] }) {
  return (
    <section id="team">
      <div className="wrap">
        <SectionHead title="Our boosters" sub="Real players who work on your order. Open a profile to see their games, stats and reviews." />
        <div className="team-grid">
          {boosters.slice(0, 12).map((b) => (
            <Link key={b.slug} className="member bst-card" href={routes.booster(b.slug)}>
              <Avatar name={b.name} url={b.avatar} size={56} />
              <div>
                <h3>{b.name}</h3>
                <p className="muted">{b.roles || ""}</p>
                {b.reviews ? (
                  <p>
                    <RatingStars value={b.rating} label={false} />{" "}
                    <small>
                      {(+(b.rating ?? 0)).toFixed(1)} ({b.reviews})
                    </small>
                  </p>
                ) : null}
                <p className="chips">
                  {(b.games || []).slice(0, 4).map((g, i) => (
                    <span key={i}>{g}</span>
                  ))}
                </p>
              </div>
            </Link>
          ))}
        </div>
      </div>
    </section>
  );
}

function Members({ st, ctx }: { st: St; ctx: ViewCtx }) {
  const list = shown(st, ctx, "member");
  if (!list.length && !ctx.admin) return null;
  return (
    <section id="team">
      <div className="wrap">
        <SectionHead title="Our boosters" sub="Real players who work on your order.">
          <AdminButton action="add" arg="member">
            + Add booster
          </AdminButton>
        </SectionHead>
        <div className="team-grid">
          {list.map((r, i, a) => {
            const d = r.data,
              av = mediaUrl(d.avatar);
            return (
              <article key={r.id} className={r.visible ? "member" : "member is-hidden"}>
                {/* eslint-disable-next-line @next/next/no-img-element -- admin picture from any host */}
                {av ? <img className="av" src={av} alt="" loading="lazy" /> : <div className="av ph">{(d.name || "?").slice(0, 1).toUpperCase()}</div>}
                <div>
                  <h3>
                    {d.name} <HiddenBadge row={r} />
                  </h3>
                  <p className="muted">{d.role}</p>
                  {d.bio ? <p>{d.bio}</p> : null}
                  <p className="chips">
                    {(d.games || []).map((g, k) => (
                      <span key={k}>{g}</span>
                    ))}
                    {d.discord ? <span className="dc">Discord: {d.discord}</span> : null}
                  </p>
                </div>
                <ItemTools row={r} first={i === 0} last={i === a.length - 1} />
              </article>
            );
          })}
        </div>
      </div>
    </section>
  );
}

/** Teams, then boosters from profiles (or the older hand-made member cards) — legacy S.teams. */
export function TeamsAndBoosters({ st, ctx, teams, boosters }: { st: St; ctx: ViewCtx; teams: TeamLike[]; boosters: BoosterCard[] }) {
  return (
    <>
      <Teams teams={teams} admin={ctx.admin} />
      {boosters.length ? <Boosters boosters={boosters} /> : <Members st={st} ctx={ctx} />}
    </>
  );
}

export function Reviews({ st, ctx, reviews, s }: { st: St; ctx: ViewCtx; reviews: ReviewsPublic | null; s: SiteData }) {
  const me = useMe();
  if (reviews) {
    const list = (reviews.items || []).slice(0, 9),
      a = reviews.site;
    if (!list.length && !ctx.admin) return null;
    const sub = a?.count
      ? `${(+(a.avg ?? 0)).toFixed(1)} out of 5 from ${a.count} review${a.count === 1 ? "" : "s"}${a.verified ? ` (${a.verified} from verified orders)` : ""}`
      : "";
    return (
      <section id="reviews" className="alt">
        <div className="wrap">
          <SectionHead title="What customers say" sub={sub}>
            {canOpen(routes.trust("reviews"), me) ? (
              <Link className="adm adm-add" href={routes.trust("reviews")}>
                Manage reviews
              </Link>
            ) : null}
          </SectionHead>
          <div className="rev-grid">
            {list.length ? list.map((r) => <ReviewCard key={r.id} r={r} />) : <p className="muted">No reviews yet. Clients can review an order once it is completed.</p>}
          </div>
        </div>
      </section>
    );
  }
  const list = shown(st, ctx, "review");
  if (!list.length && !ctx.admin) return null;
  return (
    <section id="reviews" className="alt">
      <div className="wrap">
        <SectionHead title="What customers say" sub={s.rating ? `${s.rating} out of 5${s.rating_count ? ` from ${s.rating_count} reviews` : ""}` : ""}>
          <AdminButton action="add" arg="review">
            + Add review
          </AdminButton>
        </SectionHead>
        <div className="rev-grid">
          {list.map((r, i, a) => {
            const d = r.data,
              n = Math.max(0, Math.min(5, Math.round(+(d.rating ?? 0) || 0)));
            return (
              <figure key={r.id} className={r.visible ? "rev" : "rev is-hidden"}>
                {n ? <RatingStars value={n} /> : null}
                <blockquote>{d.text}</blockquote>
                <figcaption>
                  <Avatar name={d.author} size={32} />
                  <b>{d.author}</b> {d.game ? <span className="muted">{d.game}</span> : null} <HiddenBadge row={r} />
                </figcaption>
                <ItemTools row={r} first={i === 0} last={i === a.length - 1} />
              </figure>
            );
          })}
        </div>
      </div>
    </section>
  );
}

export function Faq({ st, ctx }: { st: St; ctx: ViewCtx }) {
  const list = shown(st, ctx, "faq");
  if (!list.length && !ctx.admin) return null;
  return (
    <section id="faq">
      <div className="wrap narrow">
        <SectionHead title="Questions">
          <AdminButton action="add" arg="faq">
            + Add question
          </AdminButton>
        </SectionHead>
        {list.map((r, i, a) => (
          <details key={r.id} className={cn("faq", accClass, !r.visible && "is-hidden")}>
            <summary className={accSummaryClass}>
              {r.data.question} <HiddenBadge row={r} />
            </summary>
            <p>{r.data.answer}</p>
            <ItemTools row={r} first={i === 0} last={i === a.length - 1} />
          </details>
        ))}
      </div>
    </section>
  );
}

export function Recruit({ s, ctx, gameNames }: { s: SiteData; ctx: Ctx; gameNames: string[] }) {
  const openLogin = useUi((u) => u.openLogin);
  if (!s.recruit_title) return null;
  const skills = (s.recruit_skills || []) as string[];
  const apply = () => (ctx.signed ? openApply(gameNames) : void openLogin("up"));
  return (
    <section className="recruit">
      <div className="wrap">
        <div>
          <h2>{s.recruit_title}</h2>
          <p>{s.recruit_text || ""}</p>
        </div>
        <button type="button" className={btn("primary")} onClick={apply}>
          Apply as a booster
        </button>
      </div>
      {skills.length > 0 && (
        <div className="ticker" aria-hidden="true">
          <div>
            {[0, 1].flatMap((k) =>
              skills.map((x, i) => (
                <span key={`${k}-${i}`}>{x}</span>
              )),
            )}
          </div>
        </div>
      )}
    </section>
  );
}
