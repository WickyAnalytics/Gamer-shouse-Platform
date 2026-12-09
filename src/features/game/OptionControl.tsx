"use client";
import { useEffect, useRef } from "react";
import { money, choiceCost, type OptionGroup } from "@/features/pricing";

/** One option group on a service card: a list, tick boxes for add-ons, or from → to numbers (legacy render.optControl). */
export function OptionControl({ o, gi, v, onPick }: { o: OptionGroup; gi: number; v: unknown; onPick: (gi: number, value: unknown) => void }) {
  if (o.addon) {
    const ticked = (v as number[]) ?? [];
    return (
      <fieldset className="opt opt-add">
        <legend>{o.name}</legend>
        {o.choices.map((c, ci) => (
          <label key={ci} className="chk">
            <input
              type="checkbox"
              data-opt={gi}
              data-tick={ci}
              checked={ticked.includes(ci)}
              onChange={(e) => onPick(gi, e.target.checked ? [...ticked, ci].sort((a, b) => a - b) : ticked.filter((x) => x !== ci))}
            />{" "}
            {c.label}
            {choiceCost(c) ? <small> ({choiceCost(c)})</small> : null}
          </label>
        ))}
      </fieldset>
    );
  }
  if (!o.range)
    return (
      <label className="opt">
        <span>{o.name}</span>
        <select data-opt={gi} aria-label={o.name} value={v as number} onChange={(e) => onPick(gi, +e.target.value)}>
          {o.choices.map((c, ci) => (
            <option key={ci} value={ci}>
              {c.label}
              {c.kind === "add" && c.amt ? ` (+${money(c.amt)})` : c.kind === "pct" ? ` (+${c.amt}%)` : c.kind === "mult" ? ` (×${c.amt})` : ""}
            </option>
          ))}
        </select>
      </label>
    );
  return <RangeOpt o={o} gi={gi} v={String(v)} onPick={onPick} />;
}

/** From → to numbers. Like the old page it reacts to the "change" event (leaving the box, Enter, the arrows), and keeps
 *  "from < to": an invalid pair snaps to one step, so the price shown always matches what the database charges. */
function RangeOpt({ o, gi, v, onPick }: { o: Extract<OptionGroup, { range: object }>; gi: number; v: string; onPick: (gi: number, value: unknown) => void }) {
  const box = useRef<HTMLSpanElement>(null);
  const [a = "", b = ""] = v.split("-"),
    { min, max, step } = o.range;
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const on = (e: Event) => {
      const t = e.target as HTMLInputElement,
        ia = el.querySelector<HTMLInputElement>('[data-end="a"]'),
        ib = el.querySelector<HTMLInputElement>('[data-end="b"]');
      if (!ia || !ib) return;
      const x = +ia.value,
        y = +ib.value,
        st = +t.step || 1;
      onPick(gi, t.dataset.end === "a" && y <= x ? `${x}-${x + st}` : t.dataset.end === "b" && x >= y ? `${y - st}-${y}` : `${x}-${y}`);
    };
    el.addEventListener("change", on);
    return () => el.removeEventListener("change", on);
  }, [gi, onPick]);
  // show the snapped pair (the inputs are uncontrolled so typing isn't interrupted)
  useEffect(() => {
    const el = box.current;
    const ia = el?.querySelector<HTMLInputElement>('[data-end="a"]'),
      ib = el?.querySelector<HTMLInputElement>('[data-end="b"]');
    if (ia && ia.value !== a) ia.value = a;
    if (ib && ib.value !== b) ib.value = b;
  }, [a, b]);
  const inp = (end: "a" | "b", val: string, lo: number, hi: number) => (
    <input type="number" inputMode="numeric" data-opt={gi} data-end={end} defaultValue={val} min={lo} max={hi} step={step} aria-label={`${o.name} ${end === "a" ? "from" : "to"}`} />
  );
  return (
    <fieldset className="opt opt-range">
      <legend>{o.name}</legend>
      <span className="rng" ref={box}>
        {inp("a", a, min, max - step)}
        <span aria-hidden="true">→</span>
        {inp("b", b, min + step, max)}
      </span>
    </fieldset>
  );
}
