"use client";
import type { PageSeed } from "@/features/catalog/use-view";
import { HubHead, HubSections, useHub } from "./hub";
import { Games, Ticker } from "./sections/Lists";

/** All games: the full game grid with search, on its own page. */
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
        lead="Every game has its own price list. Pick one to see its services and prices."
      />
      <HubSections page="games" s={s} admin={ctx.admin} map={map} />
    </>
  );
}
