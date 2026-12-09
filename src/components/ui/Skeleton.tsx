import { cn } from "@/lib/cn";

const bar =
  "block h-3.5 rounded-[6px] bg-linear-90 from-surface via-surface-2 to-surface bg-size-[300%_100%] animate-shimmer";

export function Skeleton({ count = 3, className }: { count?: number; className?: string }) {
  return (
    <>
      {Array.from({ length: count }, (_, i) => (
        <div
          key={i}
          aria-hidden="true"
          className={cn("k-skel grid min-h-45 gap-3 rounded-lg border border-line bg-glass p-5", className)}
        >
          <i className={cn(bar, "h-22.5 rounded-card")} />
          <i className={bar} />
          <i className={cn(bar, "w-3/5")} />
        </div>
      ))}
    </>
  );
}
