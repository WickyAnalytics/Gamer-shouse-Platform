"use client";
import { btn } from "@/components/ui/Button";
import { useState } from "react";
import { useClientValue } from "@/lib/use-client";
import { Chip } from "@/components/ui/Chip";
import { cardClass, priceClass } from "@/components/ui/Card";
import { cn } from "@/lib/cn";
import { Countdown } from "@/components/ui/Countdown";
import { EmptyState } from "@/components/ui/EmptyState";
import { useCanBuy } from "@/features/auth/use-me";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { color } from "@/lib/color";
import { bump } from "@/lib/motion";
import { money, pmoney, type Currency } from "@/features/pricing";
import { gamesOf } from "@/features/catalog/lib/catalog";
import { AdminButton } from "@/features/admin/slots";
import { useCart } from "@/features/cart/store";
import type { Catalog, GameRow, SiteData } from "@/features/catalog/types";
import { localZone, runOpen, runPrice, runWhen, seatsLeft, type Run } from "./lib/runs";
import { useLiveRuns } from "./use-runs";

const uniq = (a: Array<string | null | undefined>) => [...new Set(a.filter((x): x is string => !!x))];
export type RunsOpts = { game?: string; service?: string; admin?: boolean };

/** Scheduled runs with filters, seats and booking (legacy product.renderRuns + app.paintRuns). Book = a seat in the cart. */
export function RunsBox({ st, runs, site, o, cur }: { st: Pick<Catalog, "items">; runs: Run[]; site: SiteData; o: RunsOpts; cur: Currency }) {
  const [f, setF] = useState({ region: "", diff: "", raid: "" });
  const zone = useClientValue(localZone, "UTC");
  const cartAdd = useCart((s) => s.add);
  const cart = useCart((s) => s.cart);
  const games = Object.fromEntries(
    gamesOf(st, { admin: false })
      .filter((g) => g.visible || o.admin)
      .map((g) => [g.data.slug, g]),
  ) as Record<string, GameRow>;
  const list = runs.filter(
    (x) => (o.admin || x.visible) && x.status !== "cancelled" && runOpen(x) && games[x.game] && (!o.game || x.game === o.game) && (!o.service || x.service_id === o.service),
  );
  useLiveRuns(list.length > 0 || !!o.admin);
  const regions = uniq(list.map((x) => x.region)),
    diffs = uniq(list.map((x) => x.difficulty)),
    raids = uniq(list.map((x) => x.title));
  const ff = { region: regions.includes(f.region) ? f.region : "", diff: diffs.includes(f.diff) ? f.diff : "", raid: raids.includes(f.raid) ? f.raid : "" };
  const shown = list.filter((x) => (!ff.region || x.region === ff.region) && (!ff.diff || x.difficulty === ff.diff) && (!ff.raid || x.title === ff.raid));
  const next = shown.find((x) => x.starts_at && seatsLeft(x) > 0);
  if (!list.length && !o.admin) return null;

  const book = (run: Run) => {
    const g = games[run.game];
    if (!g) return;
    const k = "run:" + run.id,
      have = cart[g.data.slug]?.[k] ?? 0;
    if (have >= seatsLeft(run)) return toast("No more seats left on this run.", true);
    cartAdd(g.data.slug, k);
    bump(".hdr-cart");
    toast(`Seat added: ${run.title} (${have + 1} in cart). Open the cart to check out.`);
  };
  return (
    <>
      {!o.service && (
        <div className="sec-head">
          <div>
            <h2>{site.runs_title || "Upcoming runs"}</h2>
            <p>{site.runs_text || `Book a seat in a scheduled group. Times are shown in your time zone (${zone.replace(/_/g, " ")}).`}</p>
          </div>
          {o.admin ? (
            <AdminButton action="run-new" arg={o.game || ""}>
              + Add run
            </AdminButton>
          ) : null}
        </div>
      )}
      {next && !o.service && (
        <p className="runs-next">
          <Icon name="clock" size={16} /> Next run: <b>{next.title}</b> <Countdown until={next.starts_at} label="starts in" />
        </p>
      )}
      {!o.service && list.length > 1 && (
        <div className="runs-filters" role="group" aria-label="Filter runs">
          {regions.length > 1 && (
            <div className="tag-chips" role="group" aria-label="Region">
              {["", ...regions].map((v) => (
                <Chip key={v} on={ff.region === v} onClick={() => setF({ ...f, region: v })}>
                  {v || "All regions"}
                </Chip>
              ))}
            </div>
          )}
          {diffs.length > 1 && (
            <div className="tag-chips" role="group" aria-label="Difficulty">
              {["", ...diffs].map((v) => (
                <Chip key={v} on={ff.diff === v} onClick={() => setF({ ...f, diff: v })}>
                  {v || "All difficulties"}
                </Chip>
              ))}
            </div>
          )}
          {raids.length > 1 && (
            <label className="tb-sort">
              Raid{" "}
              <select value={ff.raid} onChange={(e) => setF({ ...f, raid: e.target.value })}>
                <option value="">All</option>
                {raids.map((v) => (
                  <option key={v}>{v}</option>
                ))}
              </select>
            </label>
          )}
        </div>
      )}
      {shown.length ? (
        <ul className="runs-list">
          {shown.slice(0, o.service ? 6 : 40).map((x) => (
            <RunRow key={x.id} x={x} g={games[x.game]} o={o} cur={cur} zone={zone} onBook={() => book(x)} />
          ))}
        </ul>
      ) : (
        <EmptyState
          title={list.length ? "No run matches" : "No runs scheduled yet"}
          text={list.length ? "Try another filter." : "Use “+ Add run” to post the first one. New runs are also posted to the team’s Discord."}
        />
      )}
    </>
  );
}

function RunRow({ x, g, o, cur, zone, onBook }: { x: Run; g?: GameRow; o: RunsOpts; cur: Currency; zone: string; onBook: () => void }) {
  const buys = useCanBuy();
  const left = seatsLeft(x),
    p = runPrice(x),
    sale = p < +x.price,
    full = left <= 0,
    pct = Math.round((100 * (x.seats_taken || 0)) / Math.max(1, x.seats_total || 0));
  const notes = typeof x.notes === "string" ? x.notes : "";
  return (
    <li className={cn("run", cardClass, full && "full", !x.visible && "is-hidden")} data-run={x.id} style={{ ["--acc" as string]: color(g?.data.accent) }}>
      <div className="run-when">
        <b suppressHydrationWarning>{x.starts_at ? runWhen(x, false) : "Flex start"}</b>
        {x.starts_at && x.timezone && x.timezone !== zone ? (
          <small className="muted" suppressHydrationWarning>
            {runWhen(x).replace(runWhen(x, false), "").trim().replace(/^\(|\)$/g, "")}
          </small>
        ) : null}
        {x.starts_at ? <Countdown until={x.starts_at} label="in" /> : <small className="muted">{x.flex_note || "Starts when the group is ready"}</small>}
      </div>
      <div className="run-what">
        <h3>
          {x.title} {x.visible ? null : <span className="badge-hidden">Hidden</span>}
        </h3>
        <p className="run-tags">
          {o.game ? null : <span>{g?.data.name || x.game}</span>}
          {[x.run_type, x.difficulty, x.region].filter(Boolean).map((t, i) => (
            <span key={i}>{t}</span>
          ))}
        </p>
        {notes ? <p className="muted">{notes}</p> : null}
      </div>
      <div className="run-seats">
        <span className="run-bar" aria-hidden="true">
          <i style={{ width: `${pct}%` }} />
        </span>
        <span data-seats>{full ? "Full" : `${left} seat${left === 1 ? "" : "s"} left`}</span>
      </div>
      <div className="run-buy">
        <span className={priceClass}>
          {sale ? (
            <>
              <s>{money(+x.price)}</s>{" "}
            </>
          ) : null}
          <b>{pmoney(p, cur)}</b>
          <small>/ seat</small>
        </span>
        {buys ? (
          <button type="button" className={btn(full ? "ghost sm" : "primary sm")} data-run-book={x.id} disabled={full} onClick={onBook}>
            {full ? "Full" : "Book a seat"}
          </button>
        ) : null}
        {o.admin ? (
          <AdminButton action="run-edit" arg={x.id}>
            Edit
          </AdminButton>
        ) : null}
      </div>
    </li>
  );
}
