/** A #rrggbb colour from admin settings, or the fallback. */
export const color = (c: unknown, fallback = "#b26bff"): string =>
  typeof c === "string" && /^#[0-9a-f]{6}$/i.test(c) ? c : fallback;

/** Text colour (near-black or white) with the best contrast on a background colour. */
export function onColor(hex: string | null | undefined): string {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex ?? "");
  if (!m?.[1]) return "#fff";
  const h = m[1];
  const [r = 0, g = 0, b = 0] = [0, 2, 4]
    .map((i) => parseInt(h.slice(i, i + 2), 16) / 255)
    .map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  const L = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return (L + 0.05) / 0.05 > 1.05 / (L + 0.05) ? "#140a1f" : "#fff";
}
