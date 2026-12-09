import { useId } from "react";
import { SafeSvg } from "@/components/system/SafeHtml";
import { Media } from "@/components/ui/Media";
import { cn } from "@/lib/cn";
import { mediaUrl } from "@/lib/url";
import { gameArtSvg, teamBadgeOf, type ArtData } from "../art/art";

/** Animated key art for a game without an uploaded picture (legacy art.gameArt). */
export function GameArt({ d, className }: { d: ArtData; className?: string }) {
  const id = "ga" + useId();
  const { theme, svg } = gameArtSvg(d, id);
  return (
    <div className={cn("gart", `t-${theme}`, className)} aria-hidden="true">
      <SafeSvg markup={svg} />
      {[0, 1, 2, 3, 4, 5].map((i) => (
        <i key={i} className="gp" />
      ))}
    </div>
  );
}

/** Wide artwork: uploaded banner, else the cover, else generated key art (legacy stageArt). */
export function StageArt({ d, wide = true }: { d: ArtData & { banner?: string; cover?: string }; wide?: boolean }) {
  const u = mediaUrl(d.banner || d.cover);
  return u ? <Media url={u} className="g-img" /> : <GameArt d={d} className={wide ? "wide" : ""} />;
}

/** Monogram badge for a team without a logo (legacy art.teamBadge). */
export function TeamBadge({ name, className }: { name: unknown; className?: string }) {
  const { ini, hue } = teamBadgeOf(name);
  return (
    <span className={cn("tbadge", className)} style={{ ["--h" as string]: hue }} aria-hidden="true">
      {ini}
    </span>
  );
}
