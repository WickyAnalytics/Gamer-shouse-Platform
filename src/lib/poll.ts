// How often an open page re-reads its data. No Realtime: polling is enough, and it can't leak rows past RLS.
// Kept tiny (no imports) because the root providers use it on every page.
export const POLL = { live: 8_000, normal: 20_000, jobs: 30_000, slow: 45_000, idle: 60_000 } as const;
/** `refetchInterval` for useQuery: every `ms`, but not while the tab is hidden (and never on the server). */
export const pollEvery = (ms: number) => () => (typeof document !== "undefined" && document.hidden ? false : ms);
