"use client";
import Link from "next/link";
import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { useCurrency } from "@/features/cart/currency";
import { gamesOf, rowsOf } from "@/features/catalog/lib/catalog";
import { useView, type PageSeed } from "@/features/catalog/use-view";
import { AdminButton } from "@/features/admin/slots";
import { RunsBox } from "@/features/runs/RunsBox";
import { useAuth, can } from "@/features/auth/store";
import { HOME_SECTIONS, MOVED, sectionsFor } from "./lib/sections";
import { Hero, Promo } from "./sections/Hero";
import { Games, Hot, How, Popular, Protection, Rewards, Stats, Ticker, Values } from "./sections/Lists";
import { Faq, Recruit, Reviews, TeamsAndBoosters } from "./sections/People";
import { Contact } from "./sections/Contact";

type Page = "home" | "boosting" | "games";

/** Every section the admin can switch on/off (Arrange homepage), and the page it shows on since Stage 3. */
function useSections(seed: PageSeed, mark?: React.ReactNode) {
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
  const S: Record<string, () => React.ReactNode> = {
    promo: () => <Promo s={s} />,
    hero: () => <Hero st={st} s={s} games={games} cur={cur} mark={mark} />,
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
    protection: () => (
      <Protection s={s} guaranteePage={rowsOf(st, "page").some((r) => r.visible && r.data.slug === "guarantee")} />
    ),
    rewards: () => <Rewards s={s} signed={ctx.signed} cur={cur} />,
    teams: () => <TeamsAndBoosters st={st} ctx={ctx} teams={v.teams} boosters={v.boosters} />,
    reviews: () => <Reviews st={st} ctx={ctx} reviews={v.reviews} s={s} />,
    faq: () => <Faq st={st} ctx={ctx} />,
    recruit: () => <Recruit s={s} ctx={ctx} gameNames={rowsOf(st, "game").map((g) => g.data.name ?? "")} />,
    contact: () => <Contact s={s} games={games} discord={discord} source={st.source} />,
    help: () => <Help discord={discord} />,
  };
  const render = (page: Page) =>
    sectionsFor(s, page).map(({ k, on }) =>
      on ? (
        <Fragment key={k}>{S[k]?.()}</Fragment>
      ) : ctx.admin ? (
        <div key={k} className="wrap sec-off">
          <span className="badge-hidden">Hidden section</span> {HOME_SECTIONS.find((x) => x[0] === k)?.[1]}{" "}
          <AdminButton action="home-sections">Arrange homepage</AdminButton>
        </div>
      ) : null,
    );
  return { s, discord, render };
}
const Fragment = ({ children }: { children: React.ReactNode }) => <>{children}</>;

/** Old home anchors (#games, #contact, …) now live on other pages: send them there. #faq, #how, #reviews stay. */
function useMovedAnchors() {
  const router = useRouter();
  useEffect(() => {
    const go = () => {
      const k = window.location.hash.slice(1);
      const alias = k === "team" ? "teams" : k;
      const page = MOVED[alias as keyof typeof MOVED];
      if (page === "games") router.replace(routes.games());
      else if (page === "boosting") router.replace(routes.boosting(k));
    };
    go();
    window.addEventListener("hashchange", go);
    return () => window.removeEventListener("hashchange", go);
  }, [router]);
}

/** The home page: kept short on purpose. Select your mode, quick order, popular, how it works, reviews, FAQ, help. */
export function HomePage({ seed, mark }: { seed: PageSeed; mark?: React.ReactNode }) {
  const { render } = useSections(seed, mark);
  useMovedAnchors();
  return <>{render("home")}</>;
}

/** A hub page's top banner, in the colour of its world. */
function HubHead({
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

/** Boosting (Player 1): everything about ordering a boost, moved here from the old long home page. */
export function BoostingPage({ seed }: { seed: PageSeed }) {
  const { render } = useSections(seed);
  return (
    <>
      <HubHead
        world="p1"
        tag="P1 · Boosting"
        title="Boosting"
        lead="Real players level, rank and farm for you. You pay first, then follow every step of the job."
      >
        <Link className={btn("primary big")} href={routes.games()}>
          Pick your game <Icon name="arrow" size={18} />
        </Link>
        <Link className={btn("ghost")} href={routes.track()}>
          Track an order
        </Link>
      </HubHead>
      {render("boosting")}
    </>
  );
}

/** All games: the full game grid with search, on its own page. */
export function GamesPage({ seed }: { seed: PageSeed }) {
  const { render } = useSections(seed);
  return (
    <>
      <HubHead
        world="p1"
        tag="Choose a game"
        title="All games"
        lead="Every game has its own price list. Pick one to see its services and prices."
      />
      {render("games")}
    </>
  );
}

/** Help strip at the bottom of the home page: real ways to reach a person. */
function Help({ discord }: { discord: string }) {
  return (
    <section id="help" className="help-strip">
      <div className="wrap">
        <div className="ah-panel help-in">
          <div>
            <h2 className="ah-h3">Need a hand?</h2>
            <p className="ah-body">Ask us before you order, or check where your order is.</p>
          </div>
          <div className="hub-cta">
            <button type="button" className={btn("primary")} data-open-chat="human">
              <Icon name="chat" /> Chat with us
            </button>
            {discord ? (
              <a className={btn("ghost")} href={discord} target="_blank" rel="noopener">
                Discord
              </a>
            ) : null}
            <Link className={btn("ghost")} href={routes.track()}>
              Track an order
            </Link>
          </div>
        </div>
      </div>
    </section>
  );
}
