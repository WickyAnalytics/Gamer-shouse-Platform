"use client";
import { useMemo, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { cn } from "@/lib/cn";
import type { ShellGame } from "@/features/catalog/shell";
import { GameTile, popularGames, tileName } from "./GameTile";

const lc = (s: unknown) =>
  String(s ?? "")
    .trim()
    .toLowerCase();

/** Games mega-menu: Popular row, then every game; versions of one game (same group) sit together. */
export function MegaMenu({ games, onPick }: { games: ShellGame[]; onPick: () => void }) {
  const [q, setQ] = useState("");
  const { groups, singles } = useMemo(() => {
    const groups = new Map<string, { name: string; list: ShellGame[] }>();
    const singles: ShellGame[] = [];
    for (const g of games) {
      const k = lc(g.data.group);
      if (k) {
        if (!groups.has(k)) groups.set(k, { name: g.data.group ?? "", list: [] });
        groups.get(k)!.list.push(g);
      } else singles.push(g);
    }
    return { groups: [...groups.values()], singles };
  }, [games]);
  if (!games.length)
    return (
      <div className="wrap mega-in">
        <p className="muted">No games yet.</p>
      </div>
    );
  const ql = lc(q);
  const groupHit = (gr: { name: string; list: ShellGame[] }) =>
    !ql || lc(`${gr.name} ${gr.list.map((g) => g.data.name).join(" ")}`).includes(ql);
  const found =
    groups.filter(groupHit).reduce((n, gr) => n + gr.list.length, 0) +
    singles.filter((g) => !ql || tileName(g).includes(ql)).length;
  return (
    <div className={cn("wrap mega-in", ql && "filtering")}>
      <div className="mg-top">
        <label className="search">
          <Icon name="search" />
          <input
            id="mega-q"
            type="search"
            placeholder="Find a game"
            aria-label="Find a game"
            autoComplete="off"
            value={q}
            onChange={(e) => setQ(e.target.value)}
            autoFocus
          />
        </label>
        <span className="muted" id="mega-n" role="status" aria-live="polite">
          {ql ? `${found} found` : `${games.length} games`}
        </span>
      </div>
      <h3 className="mg-h">Popular</h3>
      <div className="mg-pop">
        {popularGames(games).map((g) => (
          <GameTile key={g.id} g={g} onPick={onPick} />
        ))}
      </div>
      <h3 className="mg-h">All games</h3>
      <div className="mg-all">
        {groups.map((gr) => (
          <div key={gr.name} className="mg-group" hidden={!groupHit(gr)}>
            <b>{gr.name}</b>
            {gr.list.map((g) => (
              <GameTile key={g.id} g={g} small onPick={onPick} />
            ))}
          </div>
        ))}
        {singles.map((g) => (
          <GameTile key={g.id} g={g} small onPick={onPick} hidden={!!ql && !tileName(g).includes(ql)} />
        ))}
      </div>
    </div>
  );
}
