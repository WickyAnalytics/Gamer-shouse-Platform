"use client";
// GitHub Pages serves 404.html for any address that has no pre-rendered file. Games, services, teams, boosters and
// pages added after the last build land here: this renders them from live data in the browser (legacy hash routes
// always worked from live data). Everything else gets the normal "Page not found".
import { useClientValue } from "@/lib/use-client";
import { NotFoundBlock } from "@/components/layout/NotFoundBlock";
import { GamePage } from "@/features/game/GamePage";
import { ServicePage } from "@/features/product/ServicePage";
import { LegalPage } from "@/features/pages/LegalPage";
import { BoosterPage, TeamPage } from "@/features/trust/Profiles";
import { useStore } from "./use-store";

const BASE = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
export const matchClientRoute = (path: string) => {
  const p = BASE && path.startsWith(BASE) ? path.slice(BASE.length) : path;
  const m = p.match(/^\/(game|service|team|booster|page)\/([A-Za-z0-9-]+)\/?$/);
  return m ? { kind: m[1] as "game" | "service" | "team" | "booster" | "page", id: decodeURIComponent(m[2]!) } : null;
};

const Busy = () => (
  <div className="wrap">
    <p className="muted" aria-busy="true">
      Loading…
    </p>
  </div>
);
const Missing = () => <NotFoundBlock title="Page not found" text="This page doesn’t exist or has moved." />;

export function ClientRoute() {
  const path = useClientValue(() => window.location.pathname, null);
  const store = useStore();
  if (path === null) return <Busy />;
  const r = matchClientRoute(path);
  if (!r) return <Missing />;
  if (r.kind === "booster") return <BoosterPage slug={r.id} />;
  if (!store.data) return store.isError ? <Missing /> : <Busy />;
  const seed = store.data;
  if (r.kind === "game") return <GamePage seed={seed} slug={r.id} />;
  if (r.kind === "service") return <ServicePage seed={seed} id={r.id} />;
  if (r.kind === "team") return <TeamPage seed={seed} slug={r.id} />;
  return <LegalPage seed={seed} slug={r.id} />;
}
