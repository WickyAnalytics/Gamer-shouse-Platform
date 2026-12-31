"use client";
/* eslint-disable @next/next/no-img-element -- profile pictures come from any host; static export can't optimise them */
import Link from "next/link";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useRef } from "react";
import { Avatar } from "@/components/ui/Avatar";
import { btn } from "@/components/ui/Button";
import { AdminIcon } from "@/components/ui/Media";
import { RatingStars } from "@/components/ui/RatingStars";
import { routes } from "@/lib/routes";
import { isVideo, mediaUrl, safeUrl } from "@/lib/url";
import { boosterProfile, profileView, teamProfile } from "@/lib/supabase/rpc/trust";
import { gamesOf, slugify, teamOffers } from "@/features/catalog/lib/catalog";
import { GameCard } from "@/features/catalog/components/GameCard";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { useCurrency } from "@/features/cart/currency";
import { canHideBooster } from "@/lib/access";
import { useCtx } from "@/features/auth/use-ctx";
import { useAuth } from "@/features/auth/store";
import { runAdminAction } from "@/features/admin/actions";
import { TeamTools } from "@/features/homepage/sections/People";
import type { Avg, BoosterProfile, OrderStats, Review, TeamProfile } from "./types";

const when = (t?: string | null) => {
  try {
    return t ? new Date(t).toLocaleDateString([], { day: "numeric", month: "short", year: "numeric" }) : "";
  } catch {
    return "";
  }
};
const dur = (h: number | null | undefined) =>
  h == null ? "–" : h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} days`;
const mins = (m: number | null | undefined) => (m == null ? "–" : m < 60 ? `${Math.round(m)} min` : dur(m / 60));

function Pic({ u, alt = "", className }: { u?: string | null; alt?: string; className?: string }) {
  const s = safeUrl(u) ? mediaUrl(u) : "";
  if (!s) return null;
  return isVideo(s) ? (
    <video className={className} src={s} muted loop playsInline controls preload="metadata" aria-label={alt} />
  ) : (
    <img className={className} src={s} alt={alt} loading="lazy" />
  );
}
const Banner = ({ u }: { u?: string | null }) =>
  safeUrl(u) ? (
    <div className="tr-banner">
      <Pic u={u} />
    </div>
  ) : (
    <div className="tr-banner tr-banner-ph" aria-hidden="true" />
  );
function Gallery({ list, name }: { list?: string[] | null; name: string }) {
  const l = (list || []).filter((u) => safeUrl(u));
  if (!l.length) return null;
  return (
    <section className="tr-sec">
      <h2>Gallery</h2>
      <div className="tr-gal">
        {l.map((u, i) => (
          <Pic key={i} u={u} alt={`${name} picture ${i + 1}`} />
        ))}
      </div>
    </section>
  );
}
function Stats({ stats, rating, views }: { stats: OrderStats | null; rating: Avg | null; views?: number }) {
  const s = stats || ({} as Partial<OrderStats>),
    r = rating || ({} as Partial<Avg>);
  return (
    <dl className="tr-stats">
      <div>
        <dt>Rating</dt>
        <dd>
          {r.count ? (
            <>
              <RatingStars value={+(r.avg ?? 0)} label={false} /> <b>{(+(r.avg ?? 0)).toFixed(1)}</b> <small>({r.count})</small>
            </>
          ) : (
            <small>No reviews yet</small>
          )}
        </dd>
      </div>
      <div>
        <dt>Completed orders</dt>
        <dd>
          <b>{+(s.completed ?? 0) || 0}</b>
        </dd>
      </div>
      <div>
        <dt>Average time to finish</dt>
        <dd>
          <b>{dur(s.avg_hours)}</b>
        </dd>
      </div>
      <div>
        <dt>First response</dt>
        <dd>
          <b>{mins(s.response_minutes)}</b>
        </dd>
      </div>
      <div>
        <dt>Profile views</dt>
        <dd>
          <b>{+(views ?? 0) || 0}</b>
        </dd>
      </div>
    </dl>
  );
}

/** A review on a team or booster page (legacy trust.reviewCard). The buttons only show; the database checks who may use them. */
export function TrustReviewCard({ r, team, hideTeam, tools, done }: { r: Review; team?: boolean; hideTeam?: boolean; tools?: boolean; done?: () => void }) {
  const meta = [r.game, r.service].filter(Boolean).join(" · ");
  const who = [
    r.booster ? (
      <Link key="b" href={routes.booster(r.booster.slug)}>
        {r.booster.name}
      </Link>
    ) : null,
    r.team && !hideTeam ? (
      <Link key="t" href={routes.team(r.team.slug)}>
        {r.team.name}
      </Link>
    ) : null,
  ].filter(Boolean);
  const feat = !!(r.featured_team && team);
  return (
    <figure className={feat ? "rev tr-rev is-featured" : "rev tr-rev"} data-rv={r.id}>
      <div className="tr-rev-top">
        <RatingStars value={r.rating} />
        {r.verified ? (
          <span className="tr-ver" title="Written by the client of a completed order">
            ✓ Verified order
          </span>
        ) : null}
        {feat ? <span className="tr-hl">★ Highlighted</span> : null}
      </div>
      <blockquote dir="auto">{r.body}</blockquote>
      <figcaption>
        <Avatar name={r.author} size={32} />
        <span>
          <b>{r.author}</b>
          {meta ? <span className="muted"> {meta}</span> : null}
          {who.length ? (
            <>
              <br />
              <small className="muted">
                {who.map((x, i) => (
                  <span key={i}>
                    {i ? " · " : ""}
                    {x}
                  </span>
                ))}
              </small>
            </>
          ) : null}
          <br />
          <small className="muted">{when(r.at)}</small>
        </span>
      </figcaption>
      {r.reply ? (
        <div className="tr-reply">
          <b>Reply from {r.reply_by || "the team"}</b>
          <p dir="auto">{r.reply}</p>
        </div>
      ) : null}
      {tools ? (
        <div className="tr-tools">
          <button type="button" className={btn("ghost sm")} data-tr="feature-team" aria-pressed={r.featured_team ? "true" : "false"} onClick={() => void runAdminAction("tr-feature", { id: r.id, on: !r.featured_team, done })}>
            {r.featured_team ? "Remove highlight" : "Highlight"}
          </button>
          <button type="button" className={btn("ghost sm")} data-tr="reply" onClick={() => void runAdminAction("tr-reply", { id: r.id, reply: r.reply, done })}>
            {r.reply ? "Edit reply" : "Reply"}
          </button>
        </div>
      ) : null}
    </figure>
  );
}

const Busy = () => (
  <div className="wrap">
    <p className="muted" aria-busy="true">
      Loading…
    </p>
  </div>
);
export const ProfileNotFound = ({ what }: { what: string }) => (
  <div className="wrap empty page-nf">
    <h1>{what} not found</h1>
    <p>This page doesn’t exist or isn’t public.</p>
    <Link className={btn("primary")} href={routes.home()}>
      Back to the store
    </Link>
  </div>
);

/** Counts one view per page load (legacy: only when the profile wasn't already cached). */
function useCountView(kind: "team" | "booster", slug: string, on: boolean) {
  const sent = useRef("");
  useEffect(() => {
    if (!on || sent.current === slug) return;
    sent.current = slug;
    void profileView(kind, slug);
  }, [kind, slug, on]);
}

/** Team page (legacy trust.teamHtml). Profile, stats and reviews come live from team_profile. */
export function TeamPage({ seed, slug }: { seed: PageSeed; slug: string }) {
  const { v, ctx } = useView(seed);
  const cur = useCurrency(v.catalog.site.data);
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const ready = useAuth((s) => s.ready);
  const q = useQuery({ queryKey: ["team-profile", slug, uid], queryFn: () => teamProfile<TeamProfile>(slug).catch(() => null), enabled: ready, staleTime: 30_000 });
  useCountView("team", slug, !!q.data);
  if (q.isPending) return <Busy />;
  const d = q.data;
  if (!d) return <ProfileNotFound what="Team" />;
  const done = () => void qc.invalidateQueries({ queryKey: ["team-profile", slug] });
  const t = d.team,
    inv = safeUrl(t.discord_invite);
  const games = v.items.filter((x) => x.kind === "game");
  const grid = gamesOf(v.catalog, { ...ctx, admin: false }).filter((g) => teamOffers(t, g.data.slug));
  return (
    <article className="tr-page">
      <Banner u={t.banner} />
      <header className="wrap tr-head">
        <div className="tr-id">
          {t.logo ? (
            <span className="tr-logo">
              <AdminIcon value={t.logo} className="tp-logo" />
            </span>
          ) : (
            <Avatar name={t.name} size={72} />
          )}
          <div>
            <p className="muted">
              <Link href={routes.home()}>Store</Link> › Teams
            </p>
            <h1>
              {t.name} {t.listed ? null : <span className="badge-hidden">Hidden</span>}
            </h1>
            {t.tagline ? <p className="lead">{t.tagline}</p> : null}
            <p className="chips">
              {(t.games || []).length ? (
                (t.games || []).map((g, i) => <span key={i}>{games.find((x) => x.data.slug === slugify(g))?.data.name || g}</span>)
              ) : (
                <span>All games</span>
              )}
            </p>
          </div>
        </div>
        <div className="row">
          {inv ? (
            <a className={btn("ghost")} href={inv} target="_blank" rel="noopener">
              Team Discord
            </a>
          ) : null}
          {d.can_edit ? (
            <button type="button" className={btn("primary")} data-tr="edit-team" onClick={() => void runAdminAction("edit-team", t.id)}>
              Edit team page
            </button>
          ) : null}
        </div>
      </header>
      <div className="wrap">
        <Stats stats={d.stats} rating={d.rating} views={t.views} />
        {t.description ? (
          <section className="tr-sec">
            <h2>About</h2>
            <p className="tr-about" dir="auto">
              {t.description}
            </p>
          </section>
        ) : null}
        <section className="tr-sec">
          <h2>Boosters</h2>
          {d.members.length ? (
            <ul className="tr-members">
              {d.members.map((m) => (
                <li key={m.slug}>
                  <Link href={routes.booster(m.slug)}>
                    <Avatar name={m.name} url={m.avatar} size={56} />
                    <b>{m.name}</b>
                    {m.leader ? <span className="tr-lead">Leader</span> : null}
                    <small className="muted">{m.roles || (m.games || []).slice(0, 3).join(", ")}</small>
                  </Link>
                </li>
              ))}
            </ul>
          ) : (
            <p className="muted">No public booster profiles yet.</p>
          )}
        </section>
        <Gallery list={t.gallery} name={t.name} />
        <section className="tr-sec" id="team-reviews">
          <h2>Customer reviews</h2>
          {d.can_edit ? <p className="muted">Highlighted reviews show first. Only your team’s leaders and the site admins see these buttons.</p> : null}
          {d.reviews.length ? (
            <div className="rev-grid">
              {d.reviews.map((r) => (
                <TrustReviewCard key={r.id} r={r} team hideTeam tools={d.can_edit} done={done} />
              ))}
            </div>
          ) : (
            <p className="muted">No reviews yet.</p>
          )}
        </section>
        <section className="tr-sec">
          <h2>Games and price lists</h2>
          <p className="muted">Open a game and type the team code when you order to send it to {t.name}.</p>
          <div className="game-grid">
            {grid.length ? grid.map((g) => <GameCard key={g.id} st={v.catalog} r={g} ctx={{ ...ctx, admin: false }} cur={cur} />) : <p className="muted">No games listed for this team yet.</p>}
          </div>
        </section>
        {ctx.admin ? <TeamTools t={{ ...t, games: t.games ?? [], tagline: t.tagline ?? null, listed: !!t.listed }} isStatic /> : null}
      </div>
    </article>
  );
}

/** Booster page (legacy trust.boosterHtml). */
export function BoosterPage({ slug }: { slug: string }) {
  const ctx = useCtx();
  const qc = useQueryClient();
  const uid = useAuth((s) => s.session?.user.id ?? "");
  const ready = useAuth((s) => s.ready);
  const q = useQuery({ queryKey: ["booster-profile", slug, uid], queryFn: () => boosterProfile<BoosterProfile>(slug).catch(() => null), enabled: ready, staleTime: 30_000 });
  useCountView("booster", slug, !!q.data && !q.data.mine);
  if (q.isPending) return <Busy />;
  const d = q.data;
  if (!d) return <ProfileNotFound what="Booster" />;
  const b = d.booster;
  return (
    <article className="tr-page">
      <Banner u={b.banner} />
      <header className="wrap tr-head">
        <div className="tr-id">
          <Avatar name={b.name} url={b.avatar} size={96} />
          <div>
            <p className="muted">
              <Link href={routes.home()}>Store</Link> › Boosters
            </p>
            <h1>
              {b.name} {b.visible ? null : <span className="badge-hidden">Hidden</span>}
            </h1>
            <p className="lead">{[b.roles, b.rank, b.region].filter(Boolean).join(" · ")}</p>
            <p className="tr-teams">
              {d.teams.map((t) => (
                <Link key={t.slug} className="chip-link" href={routes.team(t.slug)}>
                  {t.type === "solo" ? "Solo booster" : `${t.name}${t.leader ? " · leader" : ""}`}
                </Link>
              ))}
            </p>
            <p className="chips">
              {(b.games || []).map((g, i) => (
                <span key={i}>{g}</span>
              ))}
            </p>
          </div>
        </div>
        <div className="row">
          {d.mine ? (
            <Link className={btn("primary")} href={routes.myProfile()}>
              Edit my profile
            </Link>
          ) : null}
          {!d.mine && canHideBooster(ctx.me) ? (
            <button type="button" className={btn("ghost sm")} data-tr="hide-booster" onClick={() => void runAdminAction("hide-booster", { slug: b.slug, on: !b.visible, done: () => void qc.invalidateQueries({ queryKey: ["booster-profile", slug] }) })}>
              {b.visible ? "Hide this page" : "Show this page"}
            </button>
          ) : null}
        </div>
      </header>
      <div className="wrap">
        <Stats stats={d.stats} rating={d.rating} views={b.views} />
        {b.bio ? (
          <section className="tr-sec">
            <h2>About</h2>
            <p className="tr-about" dir="auto">
              {b.bio}
            </p>
          </section>
        ) : null}
        <Gallery list={b.gallery} name={b.name} />
        <section className="tr-sec">
          <h2>Reviews</h2>
          {d.reviews.length ? (
            <div className="rev-grid">
              {d.reviews.map((r) => (
                <TrustReviewCard key={r.id} r={r} />
              ))}
            </div>
          ) : (
            <p className="muted">No reviews yet.</p>
          )}
        </section>
        <p className="muted small">Booster since {when(b.since)}.</p>
      </div>
    </article>
  );
}
