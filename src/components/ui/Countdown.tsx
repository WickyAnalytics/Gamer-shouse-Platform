"use client";
import { useEffect, useState } from "react";
import { fmtLeft, parseUntil } from "@/lib/format";
import { cn } from "@/lib/cn";

/** Live countdown, updated every second (legacy kit.countdown + tickCountdowns). */
export function Countdown({ until, label = "Ends in" }: { until: string | null | undefined; label?: string }) {
  const t = parseUntil(until);
  const [now, setNow] = useState<number | null>(null);
  useEffect(() => {
    if (!Number.isFinite(t)) return;
    const tick = () => setNow(Date.now());
    tick();
    const id = setInterval(tick, 1000);
    return () => clearInterval(id);
  }, [t]);
  if (!Number.isFinite(t)) return null;
  const left = now == null ? null : t - now;
  return (
    <span className={cn("k-count inline-flex items-baseline gap-1 tabular-nums", left != null && left <= 0 && "ended")}>
      <span className="k-count-l">{label}</span>{" "}
      <b className={cn("font-display text-[1.1em]", left != null && left <= 0 && "text-mute")} suppressHydrationWarning>
        {left == null ? "··:··:··" : fmtLeft(left)}
      </b>
    </span>
  );
}
