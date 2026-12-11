"use client";
import Link from "next/link";
import { routes } from "@/lib/routes";
import { features } from "@/lib/features";
import type { PageSeed } from "@/features/catalog/use-view";
import { HubHead, HubSections, useHub } from "./hub";
import { PopularNow } from "./sections/Hero";
import { Games, Ticker } from "./sections/Lists";

/** All games: first the client picks a mode (Boosting today, Marketplace when it opens), then "Popular right now"
 *  and the full game grid with search. */
export function GamesPage({ seed }: { seed: PageSeed }) {
  const { ctx, st, s, games, cur, discord } = useHub(seed);
  const map: Record<string, () => React.ReactNode> = {
    games: () => <Games st={st} ctx={ctx} games={games} s={s} cur={cur} discord={discord} />,
    ticker: () => <Ticker games={games} />,
  };
  return (
    <>
      <HubHead
        world="p1"
        tag="Choose a game"
        title="All games"
        lead="Pick what you need first, then your game. Every game has its own price list."
      >
        <nav className="ah-tabs games-mode" aria-label="Mode">
          <Link className="ah-tab is-p1" aria-current="page" href={routes.games()}>
            Boosting
          </Link>
          <Link className="ah-tab is-p2" href={routes.marketplace()}>
            Marketplace {features.marketplace ? null : <span className="ah-px">Soon</span>}
          </Link>
        </nav>
      </HubHead>
      <PopularNow st={st} games={games} cur={cur} />
      <HubSections page="games" s={s} admin={ctx.admin} map={map} />
    </>
  );
}
