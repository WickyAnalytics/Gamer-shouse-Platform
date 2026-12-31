import { CANT_BUY } from "@/lib/access";
import { cn } from "@/lib/cn";

/** The one sentence a booster sees in place of every buy button. */
export const CantBuy = ({ className }: { className?: string }) => (
  <p className={cn("muted", className)} data-cant-buy>
    {CANT_BUY}
  </p>
);
