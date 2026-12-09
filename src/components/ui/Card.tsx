import type { HTMLAttributes } from "react";
import { cn } from "@/lib/cn";

export const cardClass = "k-card rounded-lg border border-line bg-glass p-5 shadow-1";
export const priceClass = "k-price font-display text-2xl leading-[normal] font-bold text-text tabular-nums";

export function Card({ className, ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div className={cn(cardClass, className)} {...props} />;
}

/** Sale price with the old price struck through (legacy .k-price). */
export function PriceBox({
  price,
  was,
  className,
}: {
  price: React.ReactNode;
  was?: React.ReactNode;
  className?: string;
}) {
  return (
    <p className={cn(priceClass, className)}>
      {was != null && was !== "" && <s className="me-2 text-[.6em] text-mute">{was}</s>}
      {price}
    </p>
  );
}
