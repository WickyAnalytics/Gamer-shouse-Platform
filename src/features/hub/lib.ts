// Team hub maths and helpers (legacy panels.js). The database splits all money (public.calc_shares);
// calc() below only drives the live preview in the split dialog and uses the same formulas.
export const fmt = (n: unknown) =>
  (+(n as number) || 0).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const usd = (n: unknown) => "$" + fmt(n);
export const num = (n: unknown) => (+(n as number) || 0).toLocaleString("en-US", { maximumFractionDigits: 2 });
export const day = (t?: string | null) =>
  t ? new Date(t).toLocaleDateString("en-GB", { day: "2-digit", month: "short", year: "2-digit" }) : "";

export type Share = {
  booster_id: string;
  name: string;
  done: number;
  share: number;
  paid?: boolean;
  paid_at?: string | null;
  full?: boolean;
  manual?: string | number | null;
};
export type LedgerRow = {
  id: string;
  code: string;
  service?: string | null;
  game_name?: string | null;
  customer?: string | null;
  run_type?: string | null;
  source?: string | null;
  /** null for a team leader (48): the price, the house share and the client stay with the admins */
  total: number | null;
  currency?: string | null;
  orig_price?: number | null;
  runs: number;
  seats?: number | null;
  house?: number | null;
  house_percent?: number | null;
  split_mode?: string | null;
  leftover_mode?: string | null;
  locked?: boolean;
  /** 39: why the database would not pay this order now (null = payable): order_payout_rule */
  hold?: string | null;
  imported?: boolean;
  completed_at?: string | null;
  created_at: string;
  game_rule?: { mode?: string; leftover?: string; seats?: number } | null;
  shares: Share[];
};
export type Balance = {
  id: string;
  name: string;
  email?: string | null;
  user_id?: string | null;
  active: boolean;
  linked?: boolean;
  payout_method?: string | null;
  owed: number;
  owed_runs: number;
  pending: number;
  paid_net: number;
  paid_gross: number;
  paid_runs: number;
  batches: number;
  last_paid?: string | null;
};
export type BatchLine = {
  booster_id: string;
  name: string;
  orders: number;
  runs: number;
  gross: number;
  fee: number;
  net: number;
  local: number;
};
export type Batch = { id: string; code: string; created_at: string; fx_rate: number; note?: string | null; lines: BatchLine[] };

export type SplitState = "todo" | "draft" | "final" | "held" | "paid";
/** 48: one place to pay. No split: "Pay booster" on the Orders desk. A split: a payout batch here. */
export const paidOnOrder = (r: LedgerRow) => !!r.hold?.startsWith('Already paid with "Pay booster"');
export const rstate = (r: LedgerRow): SplitState =>
  paidOnOrder(r) ? "paid" : !r.shares.length ? "todo" : r.shares.every((s) => s.paid) ? "paid" : r.locked ? (r.hold ? "held" : "final") : "draft";
export const STATE: Record<SplitState, [string, string]> = {
  todo: ["No split", "p-unpaid"],
  draft: ["Draft", "s-in_progress"],
  final: ["Ready to pay", "plan"],
  held: ["Not payable yet", "p-unpaid"],
  paid: ["Paid out", "p-paid"],
};
export const sumOf = <T,>(a: T[], k: keyof T) => a.reduce((x, y) => x + (+(y[k] as number) || 0), 0);

export type CalcOrder = {
  runs?: number | null;
  house_percent?: number | null;
  house?: number | null;
  total?: number | null;
  split_mode?: string | null;
  seats?: number | null;
  leftover_mode?: string | null;
};
export type CalcRow = { done?: number | string; manual?: number | string | null; [k: string]: unknown };
export function calc<R extends CalcRow>(o: CalcOrder, rows: R[]) {
  const runs = +(o.runs ?? 0) > 0 ? +(o.runs as number) : 1,
    hp = o.house_percent ?? o.house ?? 0,
    pool = (+(o.total ?? 0) || 0) * (1 - hp / 100),
    n = rows.length;
  const dn = (r: R) => Math.max(+(r.done as number) || 0, 0),
    cap = (r: R) => (o.split_mode === "units" ? dn(r) : Math.min(dn(r), runs));
  const sd = rows.reduce((a, r) => a + cap(r), 0);
  let out: (R & { share: number })[];
  if (!n) out = [];
  else if (o.split_mode === "manual") out = rows.map((r) => ({ ...r, share: +(r.manual as number) || 0 }));
  else if (o.split_mode === "units") out = rows.map((r) => ({ ...r, share: sd > 0 ? (pool * dn(r)) / sd : 0 }));
  else {
    const seats = (o.seats ?? 0) > 0 ? +(o.seats as number) : n,
      lft = Math.max(pool - (sd * pool) / (seats * runs), 0),
      fin = rows.filter((r) => dn(r) >= runs).length;
    out = rows.map((r) => ({
      ...r,
      share:
        (pool / seats) * (cap(r) / runs) +
        (o.leftover_mode === "finishers" && fin && dn(r) >= runs
          ? lft / fin
          : o.leftover_mode === "pro_rata" && sd > 0
            ? (lft * cap(r)) / sd
            : 0),
    }));
  }
  const paid = out.reduce((a, r) => a + r.share, 0);
  return { rows: out, pool, kept: Math.max(pool - paid, 0), paid };
}

/** What a game's saved rule suggests for a brand-new split (legacy openSplit). */
export function ruleDefaults(r: LedgerRow) {
  const gr = r.game_rule || {};
  const MODE: Record<string, string> = { equal: "seats", by: "units", typed: "manual" },
    LEFT: Record<string, string> = { shared: "finishers", pro: "pro_rata", team: "house" };
  const m = MODE[String(gr.mode || "").toLowerCase().split(" ")[0]!],
    l = LEFT[String(gr.leftover || "").toLowerCase().split(" ")[0]!];
  return { mode: m, leftover: l, seats: +(gr.seats ?? 0) > 0 ? +(gr.seats as number) : 0 };
}

export type HubFilter = "todo" | "final" | "paid" | "all";
export function filterLedger(led: LedgerRow[], filter: HubFilter, q: string) {
  const s = q.trim().toLowerCase();
  return led.filter((r) => {
    const st = rstate(r);
    if (filter === "todo" && !["todo", "draft", "held"].includes(st)) return false;
    if (filter === "final" && st !== "final") return false;
    if (filter === "paid" && st !== "paid") return false;
    if (!s) return true;
    return [r.code, r.service, r.customer, r.game_name, r.run_type, r.source, ...r.shares.map((x) => x.name)]
      .join(" ")
      .toLowerCase()
      .includes(s);
  });
}
export const countFilter = (led: LedgerRow[], f: HubFilter) =>
  led.filter((r) => {
    const s = rstate(r);
    return f === "todo" ? ["todo", "draft", "held"].includes(s) : f === "all" ? true : s === f;
  }).length;

// ── sheet import ──
export function parseCsv(text: string): string[][] {
  const first = text.split(/\r?\n/, 1)[0] || "",
    delim = first.includes("\t") && !first.includes(",") ? "\t" : ",",
    out: string[][] = [];
  let row: string[] = [],
    c = "",
    q = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]!;
    if (q) {
      if (ch === '"') {
        if (text[i + 1] === '"') {
          c += '"';
          i++;
        } else q = false;
      } else c += ch;
    } else if (ch === '"') q = true;
    else if (ch === delim) {
      row.push(c);
      c = "";
    } else if (ch === "\n") {
      row.push(c.replace(/\r$/, ""));
      out.push(row);
      row = [];
      c = "";
    } else c += ch;
  }
  if (c || row.length) {
    row.push(c);
    out.push(row);
  }
  return out.filter((r) => r.some((x) => String(x).trim()));
}
export type ImportRow = {
  date: string;
  ref: string;
  run_type: string;
  runs: number;
  service: string;
  price: number;
  currency: string;
  rate: number;
  buyer: string;
  source: string;
  note: string;
  shares: { name: string; done: number }[];
};
export function rowsFromSheet(text: string): ImportRow[] {
  const t = parseCsv(text);
  if (t.length < 2) return [];
  const head = t[0]!,
    h = head.map((x) => String(x).trim().toLowerCase()),
    at = (n: string, k = 0) => {
      let seen = 0;
      for (let i = 0; i < h.length; i++)
        if (h[i] === n) {
          if (seen === k) return i;
          seen++;
        }
      return -1;
    };
  const c = {
    date: at("date"),
    code: at("code"),
    type: at("type"),
    runs: at("runs"),
    key: at("key"),
    p1: at("price"),
    p2: at("price", 1),
    cur: at("currency"),
    rate: at("rate"),
    buyer: at("buyer"),
    from: at("boost from"),
    note: at("note"),
  };
  const blocks: { name: string; flag: number; actual: number }[] = [];
  for (let i = 0; i + 1 < h.length; i++)
    if (h[i + 1] === "done" && h[i] && !["runs", "price", "date"].includes(h[i]!))
      blocks.push({ name: String(head[i]).trim(), flag: i, actual: h[i + 2] === "actual" ? i + 2 : i + 1 });
  const val = (r: string[], i: number) => (i < 0 ? "" : String(r[i] ?? "").trim()),
    n = (s: string) => {
      const x = parseFloat(String(s).replace(/[^0-9.-]/g, ""));
      return isFinite(x) ? x : 0;
    };
  const iso = (s: string) => {
    const m = String(s).match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})/);
    return m
      ? `${m[3]}-${m[1]!.padStart(2, "0")}-${m[2]!.padStart(2, "0")}`
      : /^\d{4}-\d{2}-\d{2}/.test(s)
        ? s.slice(0, 10)
        : "";
  };
  const pi = (r: string[]) => val(r, c.p2 >= 0 ? c.p2 : c.p1);
  return t
    .slice(1)
    .filter((r) => val(r, c.date) && n(pi(r)) > 0)
    .map((r) => {
      const runs = n(val(r, c.runs)) || 1,
        shares = blocks
          .map((b) => {
            const flag = /^(true|1|yes)$/i.test(val(r, b.flag)),
              a = n(val(r, b.actual));
            return a > 0 || flag ? { name: b.name, done: a > 0 ? a : runs } : null;
          })
          .filter((x): x is { name: string; done: number } => !!x);
      return {
        date: iso(val(r, c.date)),
        ref: val(r, c.code),
        run_type: val(r, c.type),
        runs,
        service: val(r, c.key),
        price: n(pi(r)),
        currency: (val(r, c.cur) || "USD").toUpperCase(),
        rate: n(val(r, c.rate)) || 1,
        buyer: val(r, c.buyer),
        source: val(r, c.from),
        note: val(r, c.note),
        shares,
      };
    });
}

// ── csv + discord text ──
const csvCell = (v: unknown) => {
  const s = String(v ?? "");
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
export function ledgerCsv(rows: LedgerRow[]): string {
  const out: unknown[][] = [
    ["Date", "Order", "Service", "Game", "Run type", "Boost from", "Total USD", "Runs", "Booster", "Runs done", "Share USD", "Status"],
  ];
  for (const r of rows) {
    const base = [day(r.completed_at || r.created_at), r.code, r.service, r.game_name, r.run_type, r.source, r.total == null ? "" : (+r.total).toFixed(2), r.runs],
      st = STATE[rstate(r)][0];
    if (!r.shares.length) out.push([...base, "", "", "", st]);
    else r.shares.forEach((s) => out.push([...base, s.name, s.done, (+s.share).toFixed(2), s.paid ? "Paid" : st]));
  }
  return out.map((r) => r.map(csvCell).join(",")).join("\n");
}
export function batchText(b: Batch, cur: string): string {
  return (
    `${b.code} · ${day(b.created_at)} · 1 USD = ${num(b.fx_rate)} ${cur}\n` +
    b.lines.map((l) => `${l.name}: ${usd(l.net)} (${fmt(l.local)} ${cur})`).join("\n") +
    `\nTotal: ${usd(sumOf(b.lines, "net"))}`
  );
}
export function download(name: string, text: string) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type: "text/csv" }));
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 2000);
}
