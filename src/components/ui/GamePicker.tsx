"use client";
import { useState } from "react";

const slug = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, "");

/** Drop-down with a tick box per game. Submits one "games" field per ticked game (read them with FormData.getAll). */
export function GamePicker({ games, initial = [], label = "Games you play" }: { games: string[]; initial?: string[]; label?: string }) {
  // a saved value may be a game's short name ("aion-2"): match it to the listed game, keep anything unknown as its own box
  const known = (v: string) => games.find((g) => slug(g) === slug(v)) ?? v;
  const [picked, setPicked] = useState(() => [...new Set(initial.map(known))]);
  const all = [...new Set([...games, ...picked])].filter(Boolean);
  return (
    <div className="gpick">
      <span>{label}</span>
      <details>
        <summary>{picked.length ? picked.join(", ") : "Choose games"}</summary>
        <div className="gpick-list">
          {all.map((g) => (
            <label key={g} className="ck">
              <input
                type="checkbox"
                name="games"
                value={g}
                checked={picked.includes(g)}
                onChange={(e) => setPicked((p) => (e.target.checked ? [...p, g] : p.filter((x) => x !== g)))}
              />{" "}
              {g}
            </label>
          ))}
        </div>
      </details>
    </div>
  );
}
