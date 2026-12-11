import { cva } from "class-variance-authority";
import { cn } from "@/lib/cn";

// Arcade House pixel tag (styles/arcade.css .ah-px): HOT = magenta, NEW = cyan, info = the market blue.
export const badge = cva("k-badge ah-px", {
  variants: {
    tone: {
      neutral: "",
      hot: "k-hot is-hot",
      new: "k-new is-new",
      info: "k-info is-p2",
    },
  },
  defaultVariants: { tone: "neutral" },
});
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
