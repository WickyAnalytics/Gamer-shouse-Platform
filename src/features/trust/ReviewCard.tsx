import Link from "next/link";
import { Avatar } from "@/components/ui/Avatar";
import { RatingStars } from "@/components/ui/RatingStars";
import { routes } from "@/lib/routes";
import type { Review } from "./types";

/** A published review (legacy render.reviewFig). Averages come from SQL; "verified" = client of a completed order. */
export function ReviewCard({ r, children }: { r: Review; children?: React.ReactNode }) {
  return (
    <figure className="rev">
      <RatingStars value={r.rating} />
      {r.verified && (
        <span className="tr-ver" title="Written by the client of a completed order">
          ✓ Verified order
        </span>
      )}
      <blockquote dir="auto">{r.body}</blockquote>
      <figcaption>
        <Avatar name={r.author} size={32} />
        <span>
          <b>{r.author}</b>{" "}
          {[r.game, r.service].filter(Boolean).map((x, i) => (
            <span key={i}>
              {i ? " · " : ""}
              <span className="muted">{x}</span>
            </span>
          ))}
          {r.team && (
            <>
              <br />
              <small>
                <Link href={routes.team(r.team.slug)}>{r.team.name}</Link>
                {r.booster && (
                  <>
                    {" · "}
                    <Link href={routes.booster(r.booster.slug)}>{r.booster.name}</Link>
                  </>
                )}
              </small>
            </>
          )}
        </span>
      </figcaption>
      {r.reply && (
        <div className="tr-reply">
          <b>Reply from {r.reply_by || "the team"}</b>
          <p dir="auto">{r.reply}</p>
        </div>
      )}
      {children}
    </figure>
  );
}
