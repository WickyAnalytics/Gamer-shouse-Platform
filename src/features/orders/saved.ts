// The last 20 order codes this browser sent, for the Track page (localStorage gh_orders, same shape as before).
import { readJson, writeJson } from "@/lib/storage";

export type SavedOrder = { code: string; game: string; at: string };
const KEY = "gh_orders";
export const loadSaved = (): SavedOrder[] => {
  const v = readJson<unknown>(KEY, []);
  return Array.isArray(v) ? (v as SavedOrder[]) : [];
};
export const rememberOrder = (code: string, game: string) =>
  writeJson(
    KEY,
    [{ code, game, at: new Date().toISOString() }, ...loadSaved().filter((x) => x.code !== code)].slice(0, 20),
  );
