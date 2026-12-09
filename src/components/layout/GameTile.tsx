import Link from "next/link";
import { AutoBadge } from "@/components/ui/Badge";
import { AdminIcon } from "@/components/ui/Media";
import { color } from "@/lib/color";
import { routes } from "@/lib/routes";
import type { ShellGame } from "@/features/catalog/shell";

/** A game in the mega-menu, the sheet and the search (legacy shell.tile). */
export function GameTile({
  g,
  small = false,
  onPick,
  hidden,
}: {
  g: ShellGame;
  small?: boolean;
  onPick?: () => void;
  hidden?: boolean;
}) {
  const d = g.data;
  return (
    <Link
      hidden={hidden}
      className={small ? "mg-tile sm" : "mg-tile"}
      href={routes.game(d.slug)}
      style={{ "--g": color(d.accent) } as React.CSSProperties}
      onClick={onPick}
    >
      {d.icon ? (
        <AdminIcon value={d.icon} className="mg-ico" />
      ) : (
        <span className="mg-mono" aria-hidden="true">
          {(d.name || "?").slice(0, 2)}
        </span>
      )}
      <span className="mg-n">
        {d.name}
        {g.visible ? "" : <small> (hidden)</small>}
      </span>
      <AutoBadge text={d.badge} />
    </Link>
  );
}

const lc = (s: unknown) =>
  String(s ?? "")
    .trim()
    .toLowerCase();
const hot = (g: ShellGame) => (/hot/i.test(g.data.badge || "") ? 1 : 0);
/** Priority, then HOT, then most services; top 6 (legacy shell.popularGames). */
export const popularGames = (games: ShellGame[]) =>
  [...games]
    .sort(
      (a, b) =>
        (+(a.data.priority ?? "") || 99) - (+(b.data.priority ?? "") || 99) ||
        hot(b) - hot(a) ||
        b.services - a.services,
    )
    .slice(0, 6);
export const tileName = (g: ShellGame) => lc(`${g.data.name} ${g.data.group || ""}`);
