"use client";
import { useRouter, useSearchParams } from "next/navigation";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { btn } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { useAuth } from "@/features/auth/store";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { rememberOrder } from "@/features/orders/saved";
import { money } from "@/features/pricing/lib/money";
import { routes } from "@/lib/routes";
import { customOfferAccept, customOfferPublic, rankLabel } from "@/lib/supabase/rpc/ranks";

const CLOSED: Record<string, string> = {
  taken: "This link was already used.",
  cancelled: "This link was cancelled by the booster.",
  expired: "This link has expired.",
};

/** /offer/?t=… : what a booster's custom link opens (43). The client checks the price, gives a name and a contact,
 *  and an order is made. They pay on the order page, like any order: nothing starts before the payment is confirmed. */
export function OfferPage() {
  const token = useSearchParams().get("t") ?? "";
  const router = useRouter();
  const email0 = useAuth((s) => s.session?.user.email ?? "");
  const q = useQuery({ queryKey: ["offer", token], queryFn: () => customOfferPublic(token), enabled: token.length === 32, retry: false });
  const [name, setName] = useState("");
  const [discord, setDiscord] = useState("");
  const [email, setEmail] = useState("");
  const [busy, setBusy] = useState(false);
  const buys = useCanBuy();
  const o = q.data;
  return (
    <section className="wrap narrow offer" aria-labelledby="offer-h">
      <h1 id="offer-h">Custom service</h1>
      {token.length !== 32 || (!q.isPending && !o) ? (
        <p className="lead">This link is not valid. Ask your booster to send it again.</p>
      ) : !o ? (
        <p className="lead" aria-busy="true">
          Loading…
        </p>
      ) : (
        <>
          <div className="card stack-f">
            <h2 className="h3">{o.title}</h2>
            <p className="muted">
              From <b>{o.booster}</b> · {rankLabel(o.rank)} booster{o.game ? ` · ${o.game}` : ""}
            </p>
            {o.description ? <p style={{ whiteSpace: "pre-wrap" }}>{o.description}</p> : null}
            <p className="lead">
              Price: <b>{money(o.price)}</b>
            </p>
          </div>
          {o.state !== "open" ? (
            <p className="err" role="alert">
              {CLOSED[o.state]} Ask your booster for a new link.
            </p>
          ) : !buys ? (
            <CantBuy />
          ) : (
            <form
              className="card stack-f"
              onSubmit={async (e) => {
                e.preventDefault();
                setBusy(true);
                try {
                  const code = await customOfferAccept(token, name, discord, email || email0);
                  rememberOrder(code, "custom");
                  router.push(routes.track(code));
                } catch (er) {
                  toast((er as Error).message, true);
                  setBusy(false);
                }
              }}
            >
              <h2 className="h3">Order this service</h2>
              <label>
                Your name
                <input value={name} onChange={(e) => setName(e.target.value)} required maxLength={120} autoComplete="name" />
              </label>
              <label>
                Discord username
                <input value={discord} onChange={(e) => setDiscord(e.target.value)} maxLength={120} />
              </label>
              <label>
                E-mail (optional if you gave a Discord name)
                <input type="email" value={email || email0} onChange={(e) => setEmail(e.target.value)} maxLength={160} autoComplete="email" />
              </label>
              <p className="muted">
                You pay first, on the next page. The work starts when your payment is confirmed. Pay and talk to the booster only through this site.
              </p>
              <div>
                <button className={btn("primary")} disabled={busy}>
                  {busy ? "Sending…" : `Continue to payment · ${money(o.price)}`}
                </button>
              </div>
            </form>
          )}
        </>
      )}
    </section>
  );
}
