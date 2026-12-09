"use client";
import { useEffect, useRef } from "react";
import { reduced } from "@/lib/motion";
import { pmoney, type Currency } from "@/features/pricing";

/** A price that rolls from the old number to the new one when an option changes it (legacy animatePrices). */
export function PriceTag({ p, cur }: { p: number; cur: Currency }) {
  const el = useRef<HTMLElement>(null);
  const last = useRef<number | null>(null);
  useEffect(() => {
    const from = last.current;
    last.current = p;
    const b = el.current;
    if (!b || from == null || from === p || reduced()) return;
    const t0 = performance.now(),
      dur = 380;
    let raf = 0;
    const step = (t: number) => {
      const k = Math.min(1, (t - t0) / dur),
        v = from + (p - from) * (1 - Math.pow(1 - k, 3));
      b.textContent = pmoney(Math.round(v * 100) / 100, cur);
      if (k < 1) raf = requestAnimationFrame(step);
      else b.textContent = pmoney(p, cur);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [p, cur]);
  return (
    <b ref={el} data-price={p}>
      {pmoney(p, cur)}
    </b>
  );
}
