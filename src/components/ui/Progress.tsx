import { cn } from "@/lib/cn";

/** Step progress bar (order status). */
export function Progress({ steps, current, label = "Progress" }: { steps: string[]; current: number; label?: string }) {
  return (
    <ol className="k-progress m-0 flex list-none gap-1 p-0" aria-label={label}>
      {steps.map((s, i) => (
        <li
          key={s}
          aria-current={i === current ? "step" : undefined}
          className={cn(
            "relative flex-1 pt-5 text-xs text-mute",
            "before:absolute before:inset-x-0 before:top-1.5 before:h-1 before:rounded-[2px] before:bg-line",
            i < current && "done before:bg-ok",
            i === current &&
              "cur font-bold text-text before:bg-linear-90 before:from-ok before:to-site rtl:before:bg-linear-270",
          )}
        >
          {s}
        </li>
      ))}
    </ol>
  );
}
