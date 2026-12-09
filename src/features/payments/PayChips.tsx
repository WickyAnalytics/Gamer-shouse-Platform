import type { PayConfig } from "@/lib/supabase/rpc/payments";

export type PayKind = "paypal" | "crypto" | "other";
export const payMethods = (cfg: PayConfig | null | undefined): Array<"paypal" | "crypto"> =>
  !cfg ? [] : ([cfg.paypal && "paypal", cfg.crypto && "crypto"].filter(Boolean) as Array<"paypal" | "crypto">);

/** Small line icons for the payment methods (legacy render.payMark). */
export function PayMark({ k }: { k: PayKind }) {
  const p = { className: "pay-mark", width: 20, height: 20, viewBox: "0 0 24 24", "aria-hidden": true } as const;
  const s = { fill: "none", stroke: "currentColor", strokeWidth: 1.8 } as const;
  if (k === "paypal")
    return (
      <svg {...p}>
        <rect x="2" y="5" width="20" height="14" rx="3" {...s} />
        <path d="M2 10h20" {...s} />
        <path d="M6 15h4" {...s} strokeLinecap="round" />
      </svg>
    );
  if (k === "crypto")
    return (
      <svg {...p}>
        <circle cx="12" cy="12" r="9" {...s} />
        <path
          d="M10 7v10M13 7v10M9 8.5h4.5a2 2 0 0 1 0 4H9m0 0h5a2 2 0 0 1 0 4H9"
          {...s}
          strokeWidth={1.6}
          strokeLinecap="round"
        />
      </svg>
    );
  return (
    <svg {...p}>
      <path d="M4 6h16v10H8l-4 4z" {...s} strokeLinejoin="round" />
    </svg>
  );
}

/** Online methods that are switched on first, then the names typed in Site & icons (legacy render.payChips). */
export function PayChips({ cfg, typed = [] }: { cfg: PayConfig | null | undefined; typed?: string[] }) {
  const on = payMethods(cfg);
  const rest = typed.filter(
    (p) => !(on.includes("paypal") && /paypal/i.test(p)) && !(on.includes("crypto") && /crypto/i.test(p)),
  );
  if (!on.length && !rest.length) return null;
  return (
    <ul className="pay-chips" aria-label="Payment methods">
      {on.map((k) => (
        <li key={k}>
          <PayMark k={k} /> {k === "paypal" ? "PayPal" : "Crypto"}
        </li>
      ))}
      {rest.map((p, i) => (
        <li key={i}>{p}</li>
      ))}
    </ul>
  );
}
