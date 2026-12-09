// Scheduled runs (13_runs_checkout.sql): times are stored in UTC and shown in the visitor's own time zone. Pure.
export type Run = {
  id: string;
  team_id?: string;
  game: string;
  service_id?: string | null;
  title: string;
  starts_at: string | null;
  timezone?: string | null;
  flex_note?: string | null;
  difficulty?: string | null;
  region?: string | null;
  run_type?: string | null;
  price: number | string;
  sale_price?: number | string | null;
  seats_total?: number | null;
  seats_taken?: number | null;
  status?: string | null;
  visible?: boolean;
  [k: string]: unknown;
};

export const localZone = () => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
  } catch {
    return "UTC";
  }
};
const fmtIn = (d: Date, tz: string | null, o: Intl.DateTimeFormatOptions) => {
  try {
    return new Intl.DateTimeFormat(undefined, { ...o, ...(tz ? { timeZone: tz } : {}) }).format(d);
  } catch {
    return new Intl.DateTimeFormat(undefined, o).format(d);
  }
};
export const runPrice = (run: Pick<Run, "price" | "sale_price">) =>
  run.sale_price != null && +run.sale_price < +run.price ? +run.sale_price : +run.price;
export const seatsLeft = (run: Pick<Run, "seats_total" | "seats_taken">) =>
  Math.max(0, (run.seats_total || 0) - (run.seats_taken || 0));
export const runOpen = (run: Pick<Run, "status" | "starts_at">, now = Date.now()) =>
  run.status !== "cancelled" &&
  run.status !== "done" &&
  run.status !== "started" &&
  (!run.starts_at || Date.parse(run.starts_at) > now);

/** "Sat 13 Dec, 20:00" in the visitor's zone, plus the team's own zone when it differs: "(19:00 Europe/Berlin)". */
export function runWhen(run: Pick<Run, "starts_at" | "flex_note" | "timezone">, withZone = true): string {
  if (!run.starts_at) return "Flex start" + (run.flex_note ? ` · ${run.flex_note}` : "");
  const d = new Date(run.starts_at);
  const mine = localZone();
  const local = fmtIn(d, null, {
    weekday: "short",
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
  });
  const tz = run.timezone || "UTC";
  if (!withZone || tz === mine) return local;
  return `${local} (${fmtIn(d, tz, { hour: "2-digit", minute: "2-digit" })} ${tz.replace(/_/g, " ")})`;
}

const parts = (t: number | string, tz: string) =>
  Object.fromEntries(
    new Intl.DateTimeFormat("en-US", {
      timeZone: tz,
      hourCycle: "h23",
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
    })
      .formatToParts(new Date(t))
      .map((x) => [x.type, x.value]),
  ) as Record<string, string>;

/** "2026-12-13T20:00" typed in time zone `tz` → UTC ISO string (run editor). */
export function zonedToUtc(local: string, tz: string): string | null {
  const m = String(local || "").match(/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/);
  if (!m) return null;
  const guess = Date.UTC(+m[1]!, +m[2]! - 1, +m[3]!, +m[4]!, +m[5]!);
  const off = (t: number) => {
    try {
      const p = parts(t, tz);
      return Date.UTC(+p.year!, +p.month! - 1, +p.day!, +p.hour! % 24, +p.minute!) - t;
    } catch {
      return 0;
    }
  };
  let t = guess - off(guess);
  t = guess - off(t);
  return new Date(t).toISOString();
}
/** UTC ISO → "2026-12-13T20:00" in time zone `tz` (for a datetime-local input). */
export function utcToZoned(iso: string | null | undefined, tz: string): string {
  if (!iso) return "";
  try {
    const p = parts(iso, tz);
    return `${p.year}-${p.month}-${p.day}T${String(+p.hour! % 24).padStart(2, "0")}:${p.minute}`;
  } catch {
    return String(iso).slice(0, 16);
  }
}
export const ZONES = [
  "UTC",
  "Europe/London",
  "Europe/Berlin",
  "Europe/Paris",
  "Europe/Moscow",
  "America/New_York",
  "America/Chicago",
  "America/Denver",
  "America/Los_Angeles",
  "America/Sao_Paulo",
  "Asia/Dubai",
  "Asia/Riyadh",
  "Africa/Cairo",
  "Asia/Seoul",
  "Asia/Tokyo",
  "Australia/Sydney",
];
