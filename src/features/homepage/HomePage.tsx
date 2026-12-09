"use client";
import { safeUrl } from "@/lib/url";
import { useCurrency } from "@/features/cart/currency";
import { gamesOf, rowsOf } from "@/features/catalog/lib/catalog";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton } from "@/features/admin/slots";
import { RunsBox } from "@/features/runs/RunsBox";
import { useAuth, can } from "@/features/auth/store";
import { HOME_SECTIONS, homeOrder } from "./lib/sections";
import { Hero, Promo } from "./sections/Hero";
import { Games, Hot, How, Popular, Protection, Rewards, Stats, Ticker, Values } from "./sections/Lists";
import { Faq, Recruit, Reviews, TeamsAndBoosters } from "./sections/People";
import { Contact } from "./sections/Contact";

/** The homepage: sections the admin can hide and reorder (legacy render.renderHome). */
export function HomePage({ seed }: { seed: PageSeed }) {
  const { v, ctx } = useView(seed);
  const a = useAuth();
  const st = v.catalog,
    s = st.site.data,
    games = gamesOf(st, ctx),
    cur = useCurrency(s),
    discord = safeUrl(s.discord);
  const runsAdmin = ctx.signed && st.source === "db" && (ctx.catalog || !!a.access.team_leader || ["owner", "admin"].includes(a.role ?? "") || can(a, "catalog"));
  const S: Record<string, () => React.ReactNode> = {
    promo: () => <Promo s={s} />,
    hero: () => <Hero st={st} s={s} games={games} cur={cur} discord={discord} />,
    stats: () => <Stats s={s} />,
    popular: () => <Popular st={st} games={games} cur={cur} />,
    hot: () => <Hot st={st} games={games} cur={cur} />,
    runs: () =>
      v.runs.length || runsAdmin ? (
        <section id="runs">
          <div className="wrap">
            <div className="runs-box">
              <RunsBox st={st} runs={v.runs} site={s} o={{ game: "", admin: runsAdmin }} cur={cur} />
            </div>
          </div>
        </section>
      ) : null,
    ticker: () => <Ticker games={games} />,
    values: () => <Values s={s} />,
    games: () => <Games st={st} ctx={ctx} games={games} s={s} cur={cur} discord={discord} />,
    how: () => <How s={s} />,
    protection: () => <Protection s={s} guaranteePage={rowsOf(st, "page").some((r) => r.visible && r.data.slug === "guarantee")} />,
    rewards: () => <Rewards s={s} signed={ctx.signed} cur={cur} />,
    teams: () => <TeamsAndBoosters st={st} ctx={ctx} teams={v.teams} boosters={v.boosters} />,
    reviews: () => <Reviews st={st} ctx={ctx} reviews={v.reviews} s={s} />,
    faq: () => <Faq st={st} ctx={ctx} />,
    recruit: () => <Recruit s={s} ctx={ctx} gameNames={rowsOf(st, "game").map((g) => g.data.name ?? "")} />,
    contact: () => <Contact s={s} games={games} discord={discord} source={st.source} />,
  };
  return (
    <>
      {homeOrder(s).map(({ k, on }) =>
        on ? (
          <Section key={k}>{S[k]?.()}</Section>
        ) : ctx.admin ? (
          <div key={k} className="wrap sec-off">
            <span className="badge-hidden">Hidden section</span> {HOME_SECTIONS.find((x) => x[0] === k)?.[1]} <AdminButton action="home-sections">Arrange homepage</AdminButton>
          </div>
        ) : null,
      )}
    </>
  );
}
const Section = ({ children }: { children: React.ReactNode }) => <>{children}</>;
