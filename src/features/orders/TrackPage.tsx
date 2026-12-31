"use client";
import { orderKeys, POLL } from "./api";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useRef } from "react";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { backendEnabled } from "@/lib/env";
import { routes } from "@/lib/routes";
import { useClientValue } from "@/lib/use-client";
import { orderViewCode, trackOrder } from "@/lib/supabase/rpc/orders";
import { orderPayments } from "@/lib/supabase/rpc/payments";
import { useAuth } from "@/features/auth/store";
import { useShell } from "@/features/catalog/use-shell";
import { OrderCard } from "./OrderCard";
import { VaultBox } from "./VaultForm";
import { MarketPanel } from "./MarketPanel";
import { isMarketCode } from "@/lib/supabase/rpc/market";
import { loadSaved, SHOWN } from "./saved";
import { PrivateLink } from "./PrivateLink";
import { keyFor, keyInHash, saveKey } from "@/lib/order-keys";
import { ago, type ClientOrder, type OrderPay } from "./types";

// Shown after PayPal / NOWPayments send the client back (old #/track/<code>/<result>)
const PAY_NOTE: Record<string, [string, boolean]> = {
  paid: ["Payment received. Thank you!", false],
  pending: ["We’re waiting for the payment to confirm. This page updates by itself.", false],
  cancelled: ["Payment cancelled. You can try again or pay another way.", true],
  failed: ["The payment didn’t go through. Try again or pay another way.", true],
};

async function fetchOrder(code: string): Promise<ClientOrder | null> {
  if (!backendEnabled) throw new Error("Order tracking isn’t connected yet.");
  const auth = useAuth.getState();
  if (!auth.team) await auth.loadTeam();
  // 26_order_stage.sql adds the stage and the buttons; before it runs, the old function still answers
  const view = () =>
    orderViewCode<ClientOrder>(code).catch((e: Error) =>
      /order_view_code|function|schema cache/i.test(e.message) ? trackOrder<ClientOrder>(code) : Promise.reject(e),
    );
  // a private link (…#k=KEY): this browser keeps the key and the address bar loses it. A wrong key never replaces a good one.
  const linkKey = keyInHash(location.hash);
  const before = keyFor(code);
  if (linkKey) {
    saveKey(code, linkKey);
    history.replaceState(history.state, "", location.pathname + location.search);
  }
  let o = await view();
  if (linkKey && before && before !== linkKey && (!o || o.limited)) {
    saveKey(code, before);
    o = await view();
  }
  if (o && !o.limited && o.can_act !== false && o.payment_status === "unpaid" && o.status !== "cancelled")
    o.pay = await orderPayments<OrderPay>(code).catch(() => null);
  return o;
}

/** Order tracking (legacy orders.renderTrack + app.doTrack). Codes are private, so nothing here is pre-rendered. */
export function TrackPage() {
  const sp = useSearchParams();
  const router = useRouter();
  const code = (sp.get("code") || "").trim().toUpperCase();
  const pay = sp.get("pay") || "";
  const shell = useShell();
  const saved = useClientValue(() => JSON.stringify(loadSaved()), "[]");
  const input = useRef<HTMLInputElement>(null);
  const q = useQuery({
    queryKey: orderKeys.track(code),
    queryFn: () => fetchOrder(code),
    enabled: !!code,
    retry: false,
    // refresh the status every 20 s until the order is finished (the vault form keeps what is typed in it)
    refetchInterval: (qq) => {
      const o = qq.state.data;
      return o && !o.completed_at && o.status !== "completed" && o.status !== "cancelled" ? POLL.normal : false;
    },
  });
  useEffect(() => {
    if (!pay) return;
    const n = PAY_NOTE[pay];
    if (n) toast(n[0], n[1]);
    router.replace(routes.track(code || undefined));
  }, [pay, code, router]);
  useEffect(() => {
    if (input.current && code) input.current.value = code;
  }, [code]);
  // the same page opened again with another private link: only the part after # changes, so nothing reloads by itself
  const { refetch } = q;
  useEffect(() => {
    const on = () => {
      if (keyInHash(location.hash)) void refetch();
    };
    window.addEventListener("hashchange", on);
    return () => window.removeEventListener("hashchange", on);
  }, [refetch]);
  const o = q.data;
  const error = q.isError
    ? (q.error as Error).message
    : code && q.isSuccess && !o
      ? "We couldn’t find that order number. Check it and try again."
      : "";
  const list = JSON.parse(saved) as ReturnType<typeof loadSaved>;
  return (
    <div className="wrap narrow track" style={{ minHeight: "70vh" }}>
      <h1>Track your order</h1>
      <p className="lead">
        Open the private link you got when you ordered, or sign in. The order number alone shows only the status.
      </p>
      <form
        id="track-form"
        className="track-form"
        onSubmit={(e) => {
          e.preventDefault();
          const c = input.current!.value.trim().toUpperCase();
          if (!c) return;
          if (c === code) void q.refetch();
          else router.push(routes.track(c));
        }}
      >
        <input
          ref={input}
          name="code"
          defaultValue={code}
          placeholder="e.g. GH-3F9A27C1"
          required
          maxLength={40}
          autoComplete="off"
          aria-label="Order number"
        />
        <button className={btn("primary")} type="submit">
          Track
        </button>
      </form>
      {error ? <p className="err">{error}</p> : null}
      {code && q.isFetching && !o ? <p className="muted">Looking for your order…</p> : null}
      {o ? (
        <OrderCard
          o={o}
          discord={shell.site.discord}
          refresh={() => q.refetch()}
          market={isMarketCode(o.code) && !o.limited ? <MarketPanel o={o} refresh={() => q.refetch()} /> : undefined}
        />
      ) : null}
      {o && !o.limited && !o.mine ? <PrivateLink key={o.code} code={o.code} /> : null}
      {o && !o.limited && !isMarketCode(o.code) && (o.status === "pending" || o.status === "in_progress") ? (
        <VaultBox key={o.code} code={o.code} />
      ) : null}
      {list.length ? (
        <div className="saved">
          <h3>Your recent orders</h3>
          <ul>
            {list.slice(0, SHOWN).map((s) => (
              <li key={s.code}>
                <Link href={routes.track(s.code)}>{s.code}</Link>{" "}
                <span className="muted">
                  {s.game || ""} · {ago(s.at)}
                </span>
              </li>
            ))}
          </ul>
        </div>
      ) : null}
    </div>
  );
}
