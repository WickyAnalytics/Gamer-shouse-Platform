// Price import: rows copied from Excel / Google Sheets (or CSV text) → services (legacy admin.parseTable/rowsToServices).
export function parseTable(text: string): string[][] {
  const delim = text.includes("\t") ? "\t" : ",",
    rows: string[][] = [];
  let row: string[] = [],
    cur = "",
    q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i]!;
    if (q) {
      if (c === '"') {
        if (text[i + 1] === '"') {
          cur += '"';
          i++;
        } else q = false;
      } else cur += c;
    } else if (c === '"' && !cur) q = true;
    else if (c === delim) {
      row.push(cur);
      cur = "";
    } else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i++;
      row.push(cur);
      cur = "";
      if (row.some((x) => x.trim())) rows.push(row);
      row = [];
    } else cur += c;
  }
  row.push(cur);
  if (row.some((x) => x.trim())) rows.push(row);
  return rows;
}

export type ImportedService = {
  category: string;
  title: string;
  price: string;
  unit: string;
  eta: string;
  notes: string;
  includes: string[];
  badge: string;
  hot: boolean;
};
export function rowsToServices(text: string): ImportedService[] {
  const t = parseTable(text);
  if (!t.length) return [];
  const head = t[0]!.map((h) => h.trim().toLowerCase());
  const hasHead = head.some((h) => ["category", "service", "title", "price", "eta"].some((k) => h.startsWith(k)));
  const idx = (names: string[], dflt: number) => {
    const i = head.findIndex((h) => names.some((n) => h.startsWith(n)));
    return hasHead ? i : dflt;
  };
  const ix = {
    category: idx(["category"], 0),
    title: idx(["service", "title", "name"], 1),
    price: idx(["price"], 2),
    eta: idx(["eta", "time"], 3),
    notes: idx(["notes", "note", "description"], 4),
  };
  return t
    .slice(hasHead ? 1 : 0)
    .map((r) => {
      const g = (k: keyof typeof ix) => (ix[k] >= 0 ? (r[ix[k]] || "").trim() : "");
      const raw = g("price")
          .replace(/^\$/, "")
          .replace(/\s*(usd)?$/i, ""),
        n = parseFloat(raw.replace(",", "."));
      return {
        category: g("category") || "Other",
        title: g("title"),
        price: /^[\d.,]+$/.test(raw) && isFinite(n) ? String(n) : "",
        unit: "",
        eta: g("eta"),
        notes: g("notes"),
        includes: [],
        badge: "",
        hot: false,
      };
    })
    .filter((s) => s.title);
}
