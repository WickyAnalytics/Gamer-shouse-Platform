export function RatingStars({ value, label = true }: { value: number | string | null | undefined; label?: boolean }) {
  const v = Math.max(0, Math.min(5, Math.round(Number(value) || 0)));
  return (
    <span
      className="k-stars tracking-[2px] whitespace-nowrap text-gold"
      {...(label ? { role: "img", "aria-label": `${v} out of 5 stars` } : { "aria-hidden": true })}
    >
      {"★".repeat(v)}
      <span className="text-[color-mix(in_srgb,var(--gold)_22%,transparent)]">{"★".repeat(5 - v)}</span>
    </span>
  );
}
