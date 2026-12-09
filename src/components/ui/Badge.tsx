import { cva } from "class-variance-authority";
import { cn } from "@/lib/cn";

export const badge = cva(
  "k-badge inline-flex items-center gap-1 rounded-pill border px-2 py-0.5 font-body text-xs/[1.5] font-bold tracking-[.06em] whitespace-nowrap uppercase",
  {
    variants: {
      tone: {
        neutral: "border-line bg-surface-2 text-text",
        hot: "k-hot border-transparent bg-hot text-on-hot",
        new: "k-new border-transparent bg-ok text-[#06231a]",
        info: "k-info border-transparent bg-blue text-[#06112b]",
      },
    },
    defaultVariants: { tone: "neutral" },
  },
);
export type BadgeTone = "neutral" | "hot" | "new" | "info";

export function Badge({
  children,
  tone = "neutral",
  className,
}: {
  children: React.ReactNode;
  tone?: BadgeTone;
  className?: string;
}) {
  if (children === "" || children == null) return null;
  return <span className={cn(badge({ tone }), className)}>{children}</span>;
}

/** HOT / NEW / UPDATED / SALE get their own colour; anything else is neutral (legacy kit.autoBadge). */
export const badgeTone = (text: string): BadgeTone => {
  const t = text.trim().toLowerCase();
  return /hot|sale|price drop|off|deal/.test(t)
    ? "hot"
    : /new/.test(t)
      ? "new"
      : /updated|schedule/.test(t)
        ? "info"
        : "neutral";
};

export function AutoBadge({ text, className }: { text?: string | null; className?: string }) {
  const t = String(text ?? "").trim();
  if (!t) return null;
  return (
    <Badge tone={badgeTone(t)} className={className}>
      {text}
    </Badge>
  );
}
