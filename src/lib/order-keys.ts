// The orders this browser placed or opened (localStorage gh_orders), each with its private key when it has one.
// 47_buyer_key_and_booster_privacy.sql: a guest order belongs to whoever has its key. The browser makes the key, the
// database keeps only its hash, and every call about the order sends it as the x-order-key header (lib/supabase/rpc.ts).
import { readJson, writeJson } from "@/lib/storage";

export type SavedOrder = { code: string; game: string; at: string; key?: string };
const KEY = "gh_orders";
/** A lost entry is a lost key, so many more are kept than the track page lists. */
const MAX = 100;
export const ORDER_KEY_RE = /^[A-Za-z0-9_-]{40,128}$/;
const norm = (code: string) => code.trim().toUpperCase();

export const loadSaved = (): SavedOrder[] => {
  const v = readJson<unknown>(KEY, []);
  return Array.isArray(v) ? (v as SavedOrder[]).filter((x) => x && typeof x.code === "string") : [];
};
const put = (o: SavedOrder) => writeJson(KEY, [o, ...loadSaved().filter((x) => x.code !== o.code)].slice(0, MAX));

/** Puts the order at the top of the list. A key saved for it earlier stays. */
export const rememberOrder = (code: string, game: string) => {
  const key = keyFor(code);
  put({ code: norm(code), game, at: new Date().toISOString(), ...(key ? { key } : {}) });
};
/** Saves (or replaces) the key of an order, and lists the order if this browser didn't know it. */
export const saveKey = (code: string, key: string) => {
  if (!ORDER_KEY_RE.test(key)) return;
  const old = loadSaved().find((x) => x.code === norm(code));
  put({ code: norm(code), game: old?.game ?? "", at: old?.at ?? new Date().toISOString(), key });
};
export const keyFor = (code: string | null | undefined): string | undefined =>
  code ? loadSaved().find((x) => x.code === norm(code))?.key : undefined;

/** 32 random bytes as 43 URL-safe characters. */
export const newOrderKey = (): string => {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

/** The key in a private tracking link (…/track/?code=GH-XXXX#k=KEY). The part after # never reaches a server. */
export const keyInHash = (hash: string): string | undefined => {
  const k = new URLSearchParams(hash.replace(/^#/, "")).get("k") ?? "";
  return ORDER_KEY_RE.test(k) ? k : undefined;
};

/** The key to send with a database call, found from the order the call is about. */
export function keyForArgs(args: Record<string, unknown> | undefined): string | undefined {
  if (!args) return undefined;
  const page = args.p_page as { order?: unknown } | null | undefined;
  for (const c of [args.p_code, args.p_order_code]) if (typeof c === "string" && keyFor(c)) return keyFor(c);
  // support chat: the order named in the message, else the order page the visitor is on
  if (typeof args.p_body === "string") {
    const text = args.p_body.toUpperCase();
    const hit = loadSaved().find((x) => x.key && text.includes(x.code));
    if (hit) return hit.key;
  }
  return typeof page?.order === "string" ? keyFor(page.order) : undefined;
}
