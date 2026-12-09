"use client";
import { useMemo, useState } from "react";
import { btn } from "@/components/ui/Button";
import { ModalTitle } from "@/components/ui/Dialog";
import { toast } from "@/components/ui/Toast";
import { openDialog } from "@/features/admin/dialog-host";
import { num } from "@/features/pricing/lib/money";
import { saveCatalogRows } from "@/lib/supabase/rpc/catalog";

export type BulkRow = { id: string; title: string; category: string; price: string; eta: string; badge: string; visible: boolean; ref_price: string };
const COLS = [["category", "Category"], ["title", "Service"], ["price", "Price $"], ["eta", "ETA"], ["badge", "Badge"]] as const;
type TextKey = (typeof COLS)[number][0] | "ref_price";
const TEXT_KEYS: TextKey[] = ["category", "title", "price", "eta", "badge", "ref_price"];
const same = (a: BulkRow, b: BulkRow) => JSON.stringify(a) === JSON.stringify(b);
const trim = (r: BulkRow): BulkRow => ({ ...r, category: r.category.trim(), title: r.title.trim(), price: r.price.trim(), eta: r.eta.trim(), badge: r.badge.trim(), ref_price: r.ref_price.trim() });

/** Bulk edit: one row per service of a game, edit like a spreadsheet, then save once (legacy catalog.openGrid). */
export function openBulkEdit(o: { gameName: string; rows: BulkRow[]; cats: string[]; ensureCats: (names: string[]) => Promise<unknown>; done: () => Promise<unknown> }) {
  return openDialog<boolean>(`Bulk edit · ${o.gameName}`, (close) => <View {...o} close={close} />, "wide");
}
function View({ gameName, rows: init, cats, ensureCats, done, close }: { gameName: string; rows: BulkRow[]; cats: string[]; ensureCats: (n: string[]) => Promise<unknown>; done: () => Promise<unknown>; close: (v: boolean | null) => void }) {
  const [orig] = useState(() => new Map(init.map((r) => [r.id, trim(r)])));
  const [rows, setRows] = useState(init);
  const [pick, setPick] = useState<Set<string>>(new Set());
  const [pct, setPct] = useState("10");
  const [refPct, setRefPct] = useState("10");
  const [err, setErr] = useState("");
  const changed = useMemo(() => rows.filter((r) => !same(trim(r), orig.get(r.id)!)), [rows, orig]);
  const target = () => (pick.size ? rows.filter((r) => pick.has(r.id)) : rows);
  const patch = (fn: (r: BulkRow) => Partial<BulkRow> | null) => {
    const ids = new Set(target().map((r) => r.id));
    let n = 0;
    setRows((p) => p.map((r) => { const x = ids.has(r.id) ? fn(r) : null; if (x) { n++; return { ...r, ...x }; } return r; }));
    return n;
  };
  const price = (v: number) => String(Math.round(v * 100) / 100);
  const set = (id: string, k: keyof BulkRow, v: string | boolean) => setRows((p) => p.map((r) => (r.id === id ? { ...r, [k]: v } : r)));
  const confirmClose = () => {
    if (changed.length && !confirm("Close without saving your changes?")) return;
    close(null);
  };
  const paste = (e: React.ClipboardEvent<HTMLInputElement>, id: string, key: TextKey) => {
    const text = e.clipboardData.getData("text/plain");
    if (!/[\t\n]/.test(text.trim())) return;
    e.preventDefault();
    const lines = text.replace(/\r/g, "").replace(/\n$/, "").split("\n").map((l) => l.split("\t"));
    const r0 = rows.findIndex((r) => r.id === id), c0 = TEXT_KEYS.indexOf(key);
    setRows((p) => p.map((r, i) => {
      const cells = lines[i - r0];
      if (i < r0 || !cells) return r;
      const n = { ...r };
      cells.forEach((v, ci) => { const k = TEXT_KEYS[c0 + ci]; if (k) n[k] = v.trim().replace(/^\$/, ""); });
      return n;
    }));
    toast(`Pasted ${lines.length} rows. Press Save to keep them.`);
  };
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErr("");
    if (!changed.length) return setErr("Nothing changed yet.");
    const out: Record<string, unknown>[] = [];
    for (const r of changed) {
      const s = trim(r), o = orig.get(r.id)!;
      if (!s.title) return setErr("Every service needs a name.");
      if (s.price && num(s.price) === null && !/^quote$/i.test(s.price)) return setErr(`“${s.price}” is not a price. Use a number like 19.99, or leave it empty for a quote.`);
      if (s.ref_price && !(parseFloat(s.ref_price) >= 0)) return setErr("Competitor price must be a number.");
      const row: Record<string, unknown> = { id: r.id, data: {} as Record<string, string> };
      for (const [k] of COLS) if (s[k] !== o[k]) (row.data as Record<string, string>)[k] = s[k];
      if (s.visible !== o.visible) row.visible = s.visible;
      if (s.ref_price !== o.ref_price) row.ref_price = s.ref_price === "" ? null : parseFloat(s.ref_price);
      out.push(row);
    }
    try {
      await ensureCats(out.map((r) => (r.data as { category?: string }).category).filter((x): x is string => !!x));
      const n = await saveCatalogRows(out as never);
      toast(`${n} services saved`);
      await done();
      close(true);
    } catch (x) {
      setErr((x as Error).message);
    }
  };
  return (
    <form className="dlg-form editor grid-ed" onSubmit={submit}>
      <div className="ed-head">
        <ModalTitle asChild><h3>Bulk edit · {gameName}</h3></ModalTitle>
        <button type="button" className="x" aria-label="Close" onClick={confirmClose}>×</button>
      </div>
      <div className="grid-tools" role="group" aria-label="Bulk actions">
        <span className="muted" id="grid-sel">{pick.size ? `${pick.size} rows selected` : `All ${rows.length} rows`}</span>
        <label>Change price by <input id="g-pct" type="number" step="1" value={pct} size={4} aria-label="Percent change, use a minus for cheaper" onChange={(e) => setPct(e.target.value)} />%</label>
        <button type="button" className={btn("ghost sm")} onClick={() => {
          const p = parseFloat(pct) || 0;
          const n = patch((r) => { const v = num(r.price); return v === null ? null : { price: price(v * (1 + p / 100)) }; });
          toast(`${n} prices changed by ${p}%. Press Save to keep them.`);
        }}>Apply</button>
        <label>Competitor price −<input id="g-ref" type="number" min={0} max={90} step={1} value={refPct} size={3} aria-label="Percent below competitor price" onChange={(e) => setRefPct(e.target.value)} />%</label>
        <button type="button" className={btn("ghost sm")} onClick={() => {
          const p = parseFloat(refPct) || 0;
          const n = patch((r) => { const v = parseFloat(r.ref_price); return v > 0 ? { price: price(v * (1 - p / 100)) } : null; });
          toast(n ? `${n} prices set to competitor −${p}%. Press Save to keep them.` : "No selected row has a competitor price.", !n);
        }}>Apply</button>
        <button type="button" className={btn("ghost sm")} onClick={() => patch(() => ({ visible: true }))}>Show</button>
        <button type="button" className={btn("ghost sm")} onClick={() => patch(() => ({ visible: false }))}>Hide</button>
      </div>
      <p className="muted grid-help">Tick rows to change only those (no ticks = all rows). Paste cells copied from Excel or Google Sheets into any box: they fill to the right and down.</p>
      <div className="grid-wrap">
        <table className="grid">
          <thead>
            <tr>
              <th><input type="checkbox" id="g-all" aria-label="Select all rows" checked={pick.size === rows.length && rows.length > 0} onChange={(e) => setPick(e.target.checked ? new Set(rows.map((r) => r.id)) : new Set())} /></th>
              {COLS.map((c) => <th scope="col" key={c[0]}>{c[1]}</th>)}
              <th scope="col">Competitor $</th>
              <th scope="col">Visible</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id} data-id={r.id}>
                <td><input type="checkbox" className="g-pick" aria-label={`Select ${r.title}`} checked={pick.has(r.id)} onChange={(e) => setPick((p) => { const n = new Set(p); if (e.target.checked) n.add(r.id); else n.delete(r.id); return n; })} /></td>
                {COLS.map(([k, l]) => (
                  <td key={k}>
                    <input
                      data-k={k}
                      value={r[k]}
                      list={k === "category" ? "grid-cats" : undefined}
                      inputMode={k === "price" ? "decimal" : undefined}
                      size={k === "price" ? 7 : undefined}
                      aria-label={`${l} for ${r.title}`}
                      onChange={(e) => set(r.id, k, e.target.value)}
                      onPaste={(e) => paste(e, r.id, k)}
                    />
                  </td>
                ))}
                <td><input data-k="ref_price" value={r.ref_price} inputMode="decimal" size={6} aria-label={`Competitor price for ${r.title}`} onChange={(e) => set(r.id, "ref_price", e.target.value)} onPaste={(e) => paste(e, r.id, "ref_price")} /></td>
                <td><input type="checkbox" data-k="visible" checked={r.visible} aria-label={`Visible: ${r.title}`} onChange={(e) => set(r.id, "visible", e.target.checked)} /></td>
              </tr>
            ))}
          </tbody>
        </table>
        <datalist id="grid-cats">{cats.map((c) => <option key={c} value={c} />)}</datalist>
      </div>
      <p className="err" id="ed-err" role="alert">{err}</p>
      <div className="row">
        <span className="muted" id="grid-dirty" role="status" aria-live="polite">{changed.length ? `${changed.length} rows changed, not saved yet` : ""}</span>
        <button type="button" className={btn("ghost")} onClick={confirmClose}>Close</button>
        <button className={btn("primary")} type="submit">Save changes</button>
      </div>
    </form>
  );
}
