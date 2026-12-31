// Serves out/ under the GitHub Pages folder (argv[2], e.g. /Gamer-shouse-Platform) on :4173, with GitHub Pages
// behaviour: /path/ → /path/index.html, unknown paths → 404.html with status 404.
import { createServer } from "node:http";
import { readFile, stat } from "node:fs/promises";
import { join, extname } from "node:path";
import { fileURLToPath } from "node:url";
const base = (process.argv[2] || "").replace(/\/$/, "");
const root = fileURLToPath(new URL("../../../out/", import.meta.url));
const types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript",
  ".css": "text/css",
  ".json": "application/json",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".webp": "image/webp",
  ".txt": "text/plain",
  ".xml": "application/xml",
  ".ico": "image/x-icon",
  ".woff2": "font/woff2",
};
const file = async (p) => {
  try {
    const s = await stat(p);
    if (s.isDirectory()) return file(join(p, "index.html"));
    return p;
  } catch {
    return null;
  }
};
// A Linux build (the live site) writes Next's prefetch files as __next.a.b.__PAGE__.txt, a Windows build as
// __next.a/b/__PAGE__.txt. Without them a redirect right after the page opens can leave the page blank.
const nested = (p) => p.replace(/\/__next\.([^/.]+)\.([^/]+)\.txt$/, (_, a, rest) => `/__next.${a}/${rest.replaceAll(".", "/")}.txt`);
createServer(async (req, res) => {
  const url = decodeURIComponent((req.url || "/").split("?")[0]);
  if (base && !url.startsWith(base)) {
    res.writeHead(404);
    return res.end("outside base path");
  }
  const p = (await file(join(root, url.slice(base.length)))) ?? (await file(join(root, nested(url.slice(base.length)))));
  if (!p) {
    res.writeHead(404, { "content-type": types[".html"] });
    return res.end(await readFile(join(root, "404.html")).catch(() => "Not found"));
  }
  res.writeHead(200, { "content-type": types[extname(p)] || "application/octet-stream" });
  res.end(await readFile(p));
}).listen(4173, "127.0.0.1");
