"use client";
import { rowsOf } from "@/features/catalog/lib/catalog";
import type { PageSeed } from "@/features/catalog/use-view";
import dynamic from "next/dynamic";
import { HubSections, useHub } from "./hub";
import { BoostHero, BoostSteps } from "./sections/BoostHero";
import { Hot, Popular, Rewards, Stats } from "./sections/Lists";
import { Recruit } from "./sections/People";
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
    rewards: () => <Rewards s={s} signed={ctx.signed} cur={cur} />,
    recruit: () => <Recruit s={s} ctx={ctx} gameNames={rowsOf(st, "game").map((g) => g.data.name ?? "")} />,
    contact: () => <Contact s={s} games={games} discord={discord} source={st.source} />,
  };
  return (
    <>
      <BoostHero st={st} s={s} games={games} cur={cur} />
      <BoostSteps />
      <HubSections page="boosting" s={s} admin={ctx.admin} map={map} />
    </>
  );
}
