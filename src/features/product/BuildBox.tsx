"use client";
import { CantBuy } from "@/features/auth/CantBuy";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { Tooltip } from "@/components/ui/Tooltip";
import { choiceCost, pmoney, type Currency, type OptionGroup } from "@/features/pricing";
import type { SiteData } from "@/features/catalog/types";

const MODE_RE = /self\s*-?\s*play|pilot/i;
const DEFAULT_MODE_TIP =
  "Selfplay: you play on your own account together with our booster. Piloted: our booster logs into your account and plays for you. You give the login safely after checkout; only your booster can open it.";

/** The sticky "Build your order" box (legacy product.renderBuild). Prices are a preview; create_order prices again. */
export function BuildBox({
  s,
  gs,
  sel,
  unit,
  qty,
  setQty,
  disc,
  cur,
  onPick,
  buys,
  onAdd,
  onBuy,
  onAsk,
}: {
  s: SiteData;
  gs: OptionGroup[];
  sel: unknown[];
  unit: number | null;
  qty: number;
  setQty: (n: number) => void;
  disc: { code: string; percent: number } | null;
  cur: Currency;
  onPick: (gi: number, v: unknown) => void;
  buys: boolean;
  onAdd: () => void;
  onBuy: () => void;
  /** no fixed price: open the chat to ask for one (21_no_zero_orders.sql) */
  onAsk: () => void;
}) {
  const line = unit !== null ? unit * qty : null,
    off = disc && line ? Math.round(line * disc.percent) / 100 : 0;
  const rate = parseFloat(String(s.points_rate ?? "")),
    pts = line !== null && rate > 0 ? Math.floor((line - off) * rate) : 0;
  const ticks = (s.trust_ticks || []) as string[];
  return (
    <>
      <h2 id="bb-h">Build your order</h2>
      {gs.length > 0 && (
        <div className="bb-opts">
          {gs.map((g, gi) => (
            <Control key={gi} g={g} gi={gi} v={sel[gi]} s={s} onPick={onPick} />
          ))}
        </div>
      )}
      <div className="bb-qty">
        <span id="bb-q-l">Quantity</span>
        <div className="qty" role="group" aria-labelledby="bb-q-l">
          <button type="button" data-bbq="-1" aria-label="One less" disabled={qty <= 1} onClick={() => setQty(Math.max(1, qty - 1))}>
            −
          </button>
          <span aria-live="polite">{qty}</span>
          <button type="button" data-bbq="1" aria-label="One more" disabled={qty >= 99} onClick={() => setQty(Math.min(99, qty + 1))}>
            +
          </button>
        </div>
      </div>
      <div className="bb-sum" aria-live="polite">
        {line === null ? (
          <>
            <p className="bb-total">
              <span>Price</span>
              <b>Quote</b>
            </p>
            <p className="muted">We confirm the price with you on Discord before any work starts.</p>
          </>
        ) : (
          <>
            {qty > 1 && (
              <p className="o-sub">
                <span>
                  {qty} × {pmoney(unit ?? 0, cur)}
                </span>
                <b>{pmoney(+line.toFixed(2), cur)}</b>
              </p>
            )}
            {off ? (
              <p className="o-sub ok">
                <span>
                  Code {disc?.code} ({disc?.percent}%)
                </span>
                <b>−{pmoney(+off.toFixed(2), cur)}</b>
              </p>
            ) : null}
            <p className="bb-total">
              <span>Total</span>
              <b data-bb-total>{pmoney(+(line - off).toFixed(2), cur)}</b>
            </p>
            {pts ? (
              <p className="bb-pts">
                <Icon name="bolt" size={14} /> You earn <b>{pts.toLocaleString()}</b> points
              </p>
            ) : null}
          </>
        )}
      </div>
      {!buys ? (
        <CantBuy />
      ) : line === null ? (
        <div className="bb-act">
          <button type="button" className={btn("primary")} data-act="ask-price" onClick={onAsk}>
            Ask for a price
          </button>
        </div>
      ) : (
        <div className="bb-act">
          <button type="button" className={btn("ghost")} data-act="svc-add" onClick={onAdd}>
            <Icon name="bag" size={16} /> Add to cart
          </button>
          <button type="button" className={btn("primary")} data-act="svc-buy" onClick={onBuy}>
            Buy now
          </button>
        </div>
      )}
      {ticks.length > 0 && (
        <ul className="ticks bb-ticks">
          {ticks.slice(0, 4).map((t, i) => (
            <li key={i}>
              <Icon name="check" size={14} /> {t}
            </li>
          ))}
        </ul>
      )}
      {(s.currencies as string[] | undefined)?.length ? <p className="muted bb-cur">Prices are charged in USD. Other currencies are a guide.</p> : null}
    </>
  );
}

/** Segmented buttons for up to 4 choices, a list for more, tick boxes for add-ons, sliders for from → to (legacy product.control). */
function Control({ g, gi, v, s, onPick }: { g: OptionGroup; gi: number; v: unknown; s: SiteData; onPick: (gi: number, v: unknown) => void }) {
  const isMode = g.choices.some((c) => MODE_RE.test(c.label));
  const tip = isMode ? (
    <>
      {" "}
      <Tooltip label="?" tip={String(s.mode_tip || DEFAULT_MODE_TIP)} />
    </>
  ) : null;
  if (g.addon) {
    const ticked = (v as number[]) ?? [];
    return (
      <fieldset className="bb-g bb-add">
        <legend>
          {g.name} <small className="muted">(pick any)</small>
        </legend>
        {g.choices.map((c, ci) => (
          <label key={ci} className="chk">
            <input
              type="checkbox"
              data-opt={gi}
              data-tick={ci}
              checked={ticked.includes(ci)}
              onChange={(e) => onPick(gi, e.target.checked ? [...ticked, ci].sort((x, y) => x - y) : ticked.filter((x) => x !== ci))}
            />
            <span>{c.label}</span>
            {choiceCost(c) ? <small>{choiceCost(c)}</small> : null}
          </label>
        ))}
      </fieldset>
    );
  }
  if (g.range) {
    const [a = 0, b = 0] = String(v).split("-").map(Number),
      { min, max, step } = g.range;
    // sliders: keep "from < to" like the old page (an invalid pair snaps to one step)
    const pick = (end: "a" | "b", n: number) => onPick(gi, end === "a" ? (b <= n ? `${n}-${n + step}` : `${n}-${b}`) : a >= n ? `${n - step}-${n}` : `${a}-${n}`);
    const sl = (end: "a" | "b", val: number, lo: number, hi: number, lab: string) => (
      <label className="bb-sl">
        <span>
          {lab} <output>{val}</output>
        </span>
        <input type="range" data-opt={gi} data-end={end} value={val} min={lo} max={hi} step={step} aria-label={`${g.name} ${lab.toLowerCase()}`} onChange={(e) => pick(end, +e.target.value)} />
      </label>
    );
    return (
      <fieldset className="bb-g opt-range">
        <legend>{g.name}</legend>
        {sl("a", a, min, max - step, "From")}
        {sl("b", b, min + step, max, "To")}
      </fieldset>
    );
  }
  if (g.choices.length > 4)
    return (
      <label className="bb-g">
        <span>
          {g.name}
          {tip}
        </span>
        <select data-opt={gi} value={v as number} onChange={(e) => onPick(gi, +e.target.value)}>
          {g.choices.map((c, ci) => (
            <option key={ci} value={ci}>
              {c.label}
              {choiceCost(c) ? ` (${choiceCost(c)})` : ""}
            </option>
          ))}
        </select>
      </label>
    );
  return (
    <fieldset className="bb-g">
      <legend>
        {g.name}
        {tip}
      </legend>
      <div className="seg-opts">
        {g.choices.map((c, ci) => (
          <label key={ci} className="seg-o">
            <input type="radio" name={`bb-${gi}`} data-opt={gi} value={ci} checked={v === ci} onChange={() => onPick(gi, ci)} />
            <span>
              {c.label}
              {choiceCost(c) ? <small>{choiceCost(c)}</small> : null}
            </span>
          </label>
        ))}
      </div>
    </fieldset>
  );
}
