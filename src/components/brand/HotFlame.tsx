/** The goofy HOT sticker: one chunky flame with googly eyes and "HOT" on its belly. The drawing lives in
 *  styles/brand.css (.hotf), so it costs no JavaScript; `label` is what screen readers hear. */
export function HotFlame({
  size = 56,
  label = "Hot",
  className,
}: {
  size?: number;
  label?: string;
  className?: string;
}) {
  return (
    <span
      className={`hotf${className ? ` ${className}` : ""}`}
      role="img"
      aria-label={label}
      style={{ width: size, height: Math.round((size * 102) / 92) }}
    />
  );
}
