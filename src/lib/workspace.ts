// The workspace a person used last on this device, so signing in brings them back to it (access.ts homeFor).
import { readJson, writeJson } from "./storage";
import type { Workspace } from "./access";

const KEY = "gh_workspace";
type Saved = { uid?: string; ws?: Workspace } | null;

/** Kept per person: somebody else who signs in on this device starts on their own first page. */
export const lastWorkspace = (uid: string | undefined): Workspace | null => {
  const s = readJson<Saved>(KEY, null);
  return uid && s?.uid === uid ? (s.ws ?? null) : null;
};
export const rememberWorkspace = (uid: string | undefined, ws: Workspace) => {
  if (uid && lastWorkspace(uid) !== ws) writeJson(KEY, { uid, ws });
};
