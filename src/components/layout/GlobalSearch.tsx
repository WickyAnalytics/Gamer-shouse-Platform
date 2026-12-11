"use client";
import Link from "next/link";
import { useId, useMemo, useRef, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { AutoBadge } from "@/components/ui/Badge";
import { AdminIcon } from "@/components/ui/Media";
import { routes } from "@/lib/routes";
import { num, pmoney, type Currency } from "@/features/pricing/lib/money";
import { searchAll } from "@/features/catalog/lib/search";
import { useStore } from "@/features/catalog/use-store";
import type { ShellData } from "@/features/catalog/shell";
import type { ItemRow } from "@/features/catalog/types";

/** Instant search across games, services and teams, with arrow-key navigation (legacy shell search). */
export function GlobalSearch({
  shell,
  admin,
  cur,
  inSheet = false,
  onPick,
}: {
  shell: ShellData;
  admin: boolean;
  cur: Currency;
  inSheet?: boolean;
  onPick?: () => void;
}) {
  const [q, setQ] = useState("");
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const uid = useId();
  const resId = inSheet ? `sheet-res${uid}` : "gs-res"; // the header keeps the old ids (gs-q, gs-res)
  const live = useStore().data;
  const res = useMemo(() => {
    // Before the full catalog arrives, search the games in the header data.
    const items: ItemRow[] = live ? live.catalog.items : (shell.games as unknown as ItemRow[]);
    return searchAll({ items }, { admin }, live ? live.teams : shell.teams, q);
  }, [live, shell, admin, q]);
  const show = open && !!res;
  const pick = () => {
    setOpen(false);
    onPick?.();
  };
  const onKey = (e: React.KeyboardEvent) => {
    const t = e.target as HTMLElement;
    if (e.key === "Escape" && show) {
      setOpen(false);
      box.current?.querySelector("input")?.focus();
      e.preventDefault();
      return;
    }
    if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
    const items = [...(box.current?.querySelectorAll<HTMLElement>(".gs-item") ?? [])];
    if (!items.length) return;
    e.preventDefault();
    const i = items.indexOf(t);
    const n = e.key === "ArrowDown" ? (i < 0 ? 0 : Math.min(i + 1, items.length - 1)) : i <= 0 ? -1 : i - 1;
    (n < 0 ? box.current?.querySelector("input") : items[n])?.focus();
  };
  const n = res ? res.g.length + res.s.length + res.t.length : 0;
  return (
    <div
      ref={box}
      className={inSheet ? "gsearch in-sheet" : "gsearch"}
      role="search"
      onKeyDown={onKey}
      onBlur={(e) => !e.currentTarget.contains(e.relatedTarget as Node) && setOpen(false)}
    >
      <label className="search">
        <Icon name="search" />
        <input
          type="search"
          id={inSheet ? undefined : "gs-q"}
          placeholder={inSheet ? "Search games, services, teams" : "Search games and services"}
          aria-label="Search games, services and teams"
          aria-controls={resId}
          autoComplete="off"
          value={q}
          onChange={(e) => {
            setQ(e.target.value);
            setOpen(true);
          }}
          onFocus={() => setOpen(true)}
        />
      </label>
      <div id={resId} className={inSheet ? "gs-res static" : "gs-res"} hidden={!show}>
        {show && res && (
          <>
            {!n ? (
              <p className="gs-none">
                Nothing found. Try another word, or{" "}
                <Link href={routes.boosting("contact")} onClick={pick}>
                  ask us
                </Link>
                .
              </p>
            ) : (
              <>
                <p className="sr" role="status">
                  {n} results
                </p>
                {res.g.length > 0 && (
                  <>
                    <h4>Games</h4>
                    <ul>
                      {res.g.map((x) => (
                        <li key={x.id}>
                          <Link className="gs-item" href={routes.game(x.data.slug)} onClick={pick}>
                            {x.data.icon ? (
                              <AdminIcon value={x.data.icon} className="gs-ico" />
                            ) : (
                              <span className="gs-mono" aria-hidden="true">
                                {(x.data.name ?? "").slice(0, 2)}
                              </span>
                            )}
                            <span>{x.data.name}</span>
                            <AutoBadge text={x.data.badge} />
                          </Link>
                        </li>
                      ))}
                    </ul>
                  </>
                )}
                {res.s.length > 0 && (
                  <>
                    <h4>Services</h4>
                    <ul>
                      {res.s.map((r) => {
                        const p = num(r.data.price);
                        return (
                          <li key={r.id}>
                            <Link
                              className="gs-item"
                              href={`${routes.game(r.data.game)}?q=${encodeURIComponent(r.data.title ?? "")}`}
                              onClick={pick}
                            >
                              <span>
                                <b>{r.data.title}</b>
                                <small>
                                  {res.byslug[r.data.game]?.data.name} · {r.data.category || ""}
                                </small>
                              </span>
                              <em>{p !== null ? pmoney(p, cur) : "Quote"}</em>
                            </Link>
                          </li>
                        );
                      })}
                    </ul>
                  </>
                )}
                {res.t.length > 0 && (
                  <>
                    <h4>Teams</h4>
                    <ul>
                      {res.t.map((x) => (
                        <li key={x.slug}>
                          <Link className="gs-item" href={routes.team(x.slug)} onClick={pick}>
                            <span>{x.name}</span>
                            <small>{x.tagline || ""}</small>
                          </Link>
                        </li>
                      ))}
                    </ul>
                  </>
                )}
              </>
            )}
          </>
        )}
      </div>
    </div>
  );
}
