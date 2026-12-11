"use client";
import Link from "next/link";
import { routes } from "@/lib/routes";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { rowsOf } from "@/features/catalog/lib/catalog";
import type { PageSeed } from "@/features/catalog/use-view";
import dynamic from "next/dynamic";
import { HubHead, HubSections, useHub } from "./hub";
import { Hot, Popular, Protection, Rewards, Stats, Values } from "./sections/Lists";
import { Recruit, TeamsAndBoosters } from "./sections/People";
import { Contact } from "./sections/Contact";

// The runs schedule is off by default and shows only when runs exist: its own chunk, loaded only when it renders.
const RunsBox = dynamic(() => import("@/features/runs/RunsBox").then((m) => m.RunsBox));

/** Boosting (Player 1): everything about ordering a boost, moved here from the old long home page. */
export function BoostingPage({ seed }: { seed: PageSeed }) {
  const { v, ctx, st, s, games, cur, discord, runsAdmin } = useHub(seed);
  const map: Record<string, () => React.ReactNode> = {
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
    values: () => <Values s={s} />,
    protection: () => (
      <Protection s={s} guaranteePage={rowsOf(st, "page").some((r) => r.visible && r.data.slug === "guarantee")} />
    ),
    rewards: () => <Rewards s={s} signed={ctx.signed} cur={cur} />,
    teams: () => <TeamsAndBoosters st={st} ctx={ctx} teams={v.teams} boosters={v.boosters} />,
    recruit: () => <Recruit s={s} ctx={ctx} gameNames={rowsOf(st, "game").map((g) => g.data.name ?? "")} />,
    contact: () => <Contact s={s} games={games} discord={discord} source={st.source} />,
  };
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
      <HubSections page="boosting" s={s} admin={ctx.admin} map={map} />
    </>
  );
}
