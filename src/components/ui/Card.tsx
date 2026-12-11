import type { HTMLAttributes } from "react";
import { cn } from "@/lib/cn";

// Arcade House panel: ink outline, small hard shadow (styles/arcade.css .ah-panel).
export const cardClass = "k-card ah-panel";
export const priceClass = "k-price font-title text-2xl leading-[normal] text-gold tabular-nums";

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
