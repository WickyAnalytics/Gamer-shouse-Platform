import { esc } from "./html";
import { safeUrl } from "./url";

/** The small Markdown subset admins use for pages (legacy render.mdLite): # headings, **bold**, *italic*, - / 1. lists,
 *  [links](url) and paragraphs. Everything is escaped first, then only these tags are added, so the output is safe;
 *  SafeHtml still runs it through DOMPurify in the browser as a second fence. */
export function mdLite(src: unknown): string {
  const inline = (t: string) =>
    esc(t)
      .replace(/\*\*(.+?)\*\*/g, "<b>$1</b>")
      .replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<i>$2</i>")
      .replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (_m, txt: string, url: string) => {
        const u = safeUrl(url.replace(/&amp;/g, "&"));
        return u
          ? `<a href="${esc(u)}"${/^https?:/i.test(u) ? ' target="_blank" rel="noopener"' : ""}>${txt}</a>`
          : txt;
      });
  const out: string[] = [];
  let para: string[] = [],
    list: { tag: "ul" | "ol"; items: string[] } | null = null;
  const flushP = () => {
    if (para.length) out.push(`<p dir="auto">${para.join("<br>")}</p>`);
    para = [];
  };
  const flushL = () => {
    if (list) out.push(`<${list.tag}>${list.items.map((x) => `<li dir="auto">${x}</li>`).join("")}</${list.tag}>`);
    list = null;
  };
  for (const raw of String(src || "")
    .replace(/\r/g, "")
    .split("\n")) {
    const l = raw.trim(),
      h = l.match(/^(#{1,3})\s+(.+)$/),
      ul = l.match(/^[-*]\s+(.+)$/),
      ol = l.match(/^\d+[.)]\s+(.+)$/);
    if (!l) {
      flushP();
      flushL();
      continue;
    }
    if (h) {
      flushP();
      flushL();
      const n = (h[1] ?? "").length + 1;
      out.push(`<h${n}>${inline(h[2] ?? "")}</h${n}>`);
      continue;
    }
    const li = ul ?? ol;
    if (li) {
      flushP();
      const tag = ul ? "ul" : "ol";
      if (list && list.tag !== tag) flushL();
      (list ??= { tag, items: [] }).items.push(inline(li[1] ?? ""));
      continue;
    }
    flushL();
    para.push(inline(l));
  }
  flushP();
  flushL();
  return out.join("");
}
