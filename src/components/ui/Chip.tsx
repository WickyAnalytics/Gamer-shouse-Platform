import type { ButtonHTMLAttributes } from "react";
import { cn } from "@/lib/cn";

export const chipClass = (on = false, className?: string) =>
  cn(
    "k-chip ah-chip", // Arcade House chip (styles/arcade.css); the selected one gets a cyan outline
    on && "on",
    className,
  );

export function Chip({
  on = false,
  className,
  children,
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { on?: boolean }) {
  return (
    <button type="button" aria-pressed={on} className={chipClass(on, className)} {...props}>
      {children}
    </button>
  );
}
