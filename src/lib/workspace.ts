// The workspace a person used last on this device: the menus show its links, and signing in brings them back to it
// (access.ts homeFor). It changes what is shown, never what somebody may do.
import { useSyncExternalStore } from "react";
import { readJson, writeJson } from "./storage";
import type { Workspace } from "./access";

const KEY = "gh_workspace";
type Saved = { uid?: string; ws?: Workspace } | null;
const listeners = new Set<() => void>();

/** Kept per person: somebody else who signs in on this device starts on their own first page. */
export const lastWorkspace = (uid: string | undefined): Workspace | null => {
  const s = readJson<Saved>(KEY, null);
  return uid && s?.uid === uid ? (s.ws ?? null) : null;
};
export const rememberWorkspace = (uid: string | undefined, ws: Workspace) => {
  if (!uid || lastWorkspace(uid) === ws) return;
  writeJson(KEY, { uid, ws });
  listeners.forEach((f) => f());
};
const subscribe = (f: () => void) => {
  listeners.add(f);
  window.addEventListener("storage", f); // another tab switched
  return () => {
    listeners.delete(f);
    window.removeEventListener("storage", f);
  };
};
export const useLastWorkspace = (uid: string | undefined) =>
  useSyncExternalStore(
    subscribe,
    () => lastWorkspace(uid),
    () => null,
  );
