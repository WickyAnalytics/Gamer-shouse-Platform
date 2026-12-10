import { cva, type VariantProps } from "class-variance-authority";
import { forwardRef, type ButtonHTMLAttributes } from "react";
import { cn } from "@/lib/cn";

// Redesign stage 1: primary = gold sticker button with a dark outline and hard shadow; ghost = slate.
// Legacy .btn / .btn.primary / .btn.ghost / .sm / .big / .link-btn / .danger / .warn-b, as Tailwind.
// "btn" + the variant name stay on the element as plain hook classes, so context rules in the carried-over
// feature CSS (e.g. ".hero-pick .btn") still apply.
export const buttonVariants = cva(
  "btn inline-flex cursor-pointer items-center justify-center gap-2 rounded-pill border-2 border-transparent font-display font-semibold no-underline transition-[background,border-color,color,filter,transform] duration-150 disabled:cursor-default disabled:opacity-50",
  {
    variants: {
      variant: {
        primary:
          "primary border-ink bg-gold text-ink shadow-[0_4px_0_var(--ink)] hover:brightness-105 disabled:hover:brightness-100 motion-safe:hover:-translate-y-px motion-safe:active:translate-y-0.5 active:shadow-[0_2px_0_var(--ink)]",
        ghost: "ghost border-line bg-slate text-text hover:border-accent hover:text-text",
        plain: "bg-transparent text-text",
        danger: "danger border-danger bg-transparent text-[#ffb3b3]",
        warn: "warn-b border-gold bg-transparent text-gold",
        link: "link-btn !rounded-none !border-0 bg-transparent !p-0 font-semibold text-accent underline underline-offset-3",
      },
      // leading-[normal] after the size: the old .btn set `font: 600 16px var(--body)`, which resets line-height
      size: { sm: "sm px-3.5 py-1.75 text-[14px] leading-[normal]", md: "px-5.5 py-3 text-[16px] leading-[normal]", big: "big px-7 py-3.75 text-[18px] leading-[normal]" },
    },
    defaultVariants: { variant: "ghost", size: "md" },
  },
);

export type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & VariantProps<typeof buttonVariants>;

export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { className, variant, size, type = "button", ...props },
  ref,
) {
  return <button ref={ref} type={type} className={cn(buttonVariants({ variant, size }), className)} {...props} />;
});

type V = NonNullable<VariantProps<typeof buttonVariants>["variant"]>;
type S = NonNullable<VariantProps<typeof buttonVariants>["size"]>;
/** Button classes from the old class words, for links and plain elements styled as buttons: btn("primary sm"). */
export function btn(spec = "", extra?: string) {
  const w = spec.split(/\s+/);
  const variant = (["primary", "ghost", "plain", "danger", "warn", "link"] as V[]).find((v) => w.includes(v));
  const size = (["sm", "big"] as S[]).find((s) => w.includes(s));
  const rest = w.filter((x) => x && x !== variant && x !== size && x !== "btn");
  return cn(buttonVariants({ variant, size }), rest.join(" "), extra);
}
