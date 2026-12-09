import type { ButtonHTMLAttributes } from "react";
import { cn } from "@/lib/cn";

export const chipClass = (on = false, className?: string) =>
  cn(
    "k-chip duration-base inline-flex min-h-9 cursor-pointer items-center gap-2 rounded-pill border border-line bg-white/3 px-3 py-1 font-body text-sm leading-[normal] font-semibold text-text transition-[border-color,background] hover:border-accent",
    on && "on border-accent bg-[color-mix(in_srgb,var(--acc)_26%,var(--panel))] text-white",
    className,
  );

export function Chip({
  on = false,
  className,
  children,
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { on?: boolean }) {
  return (
    <button
      type="button"
      aria-pressed={on}
      className={chipClass(on, className)}
      {...props}
    >
      {children}
    </button>
  );
}
