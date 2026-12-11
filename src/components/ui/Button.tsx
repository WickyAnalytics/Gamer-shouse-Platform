import { cva, type VariantProps } from "class-variance-authority";
import { forwardRef, type ButtonHTMLAttributes } from "react";
import { cn } from "@/lib/cn";

// Arcade House (docs/DESIGN_SYSTEM.md): every button on the site is the `.ah-btn` sticker key from
// styles/arcade.css (layer components, so utilities passed in className still win).
//   primary = gold, the ONE main action on a screen · ghost = slate · p1 / p2 = the Boosting / Market worlds
//   danger / warn = outlined · plain = bare text button · link = looks like a link.
// "btn" + the old variant name stay on the element as hook classes for context rules (e.g. ".hero-pick .btn").
export const buttonVariants = cva("btn", {
  variants: {
    variant: {
      primary: "primary ah-btn is-cta",
      ghost: "ghost ah-btn",
      p1: "ah-btn is-p1",
      p2: "ah-btn is-p2",
      plain:
        "inline-flex cursor-pointer items-center justify-center gap-2 border-0 bg-transparent font-display font-semibold text-text",
      danger: "danger ah-btn is-danger",
      warn: "warn-b ah-btn is-warn",
      link: "link-btn inline cursor-pointer border-0 bg-transparent p-0 font-display font-semibold text-p1-hi underline underline-offset-3",
    },
    size: { sm: "sm is-sm", md: "", big: "big is-lg" },
  },
  defaultVariants: { variant: "ghost", size: "md" },
});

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
  const variant = (["primary", "ghost", "p1", "p2", "plain", "danger", "warn", "link"] as V[]).find((v) =>
    w.includes(v),
  );
  const size = (["sm", "big"] as S[]).find((s) => w.includes(s));
  const rest = w.filter((x) => x && x !== variant && x !== size && x !== "btn");
  return cn(buttonVariants({ variant, size }), rest.join(" "), extra);
}
