// Formatting helpers shared by every feature. Money is always USD from the database; display currency is a guide.

/** "1d 02:03:04", "00:05:00", or "ended". */
export function fmtLeft(ms: number): string {
  if (ms <= 0) return "ended";
  const s = Math.floor(ms / 1000);
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  const x = s % 60;
  const p = (n: number) => String(n).padStart(2, "0");
  return (d ? `${d}d ` : "") + `${p(h)}:${p(m)}:${p(x)}`;
}

/** Parses "2026-12-24 18:00" or an ISO string; NaN when it is not a date. */
export const parseUntil = (iso: unknown): number =>
  Date.parse(
    String(iso ?? "")
      .trim()
      .replace(/^(\d{4}-\d{2}-\d{2})\s+/, "$1T"),
  );
