"use client";
import Link from "next/link";
import { Drawer, DrawerClose, DrawerTitle } from "@/components/ui/Drawer";
import { btn } from "@/components/ui/Button";
import { EmptyState } from "@/components/ui/EmptyState";
import { Icon } from "@/components/ui/Icon";
import { AdminIcon } from "@/components/ui/Media";
import { color } from "@/lib/color";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { pmoney } from "@/features/pricing/lib/money";
import { gamesOf } from "@/features/catalog/lib/catalog";
import { useStore } from "@/features/catalog/use-store";
import type { Run } from "@/features/runs/lib/runs";
import { seatsLeft } from "@/features/runs/lib/runs";
import { cartLines, cartSum, totalText, type CartLine } from "./lib/cart";
import { useCurrency } from "./currency";
import { useCart, usePicks } from "./store";

/** + / − on a cart line, for any game (legacy app.cartActIn). Seats on a run stop at the seats left. */
export function cartStep(game: string, l: CartLine, kind: "inc" | "dec") {
  const c = useCart.getState().cart[game]?.[l.r.id] ?? 0,
    max = l.run ? seatsLeft(l.run) : 99;
  useCart.getState().setQty(game, l.r.id, kind === "inc" ? Math.min(max, c + 1) : c - 1);
}

/** The cart drawer lists every game with something in it; checkout is per game (legacy render.renderCartDrawer). */
export function CartDrawer() {
  const open = useUi((u) => u.cartOpen);
  const setOpen = useUi((u) => u.setCart);
  const openCheckout = useUi((u) => u.openCheckout);
  const store = useStore().data;
  const buys = useCanBuy();
  const cart = useCart((s) => s.cart);
  const picks = usePicks((s) => s.picks);
  const cur = useCurrency(store?.catalog.site.data);
  const st = { items: store?.catalog.items ?? [], runs: (store?.runs ?? []) as unknown as Run[] };
  const games = gamesOf(st, { admin: false })
    .map((g) => ({ g, lines: cartLines(st, g, cart[g.data.slug] ?? {}, picks) }))
    .filter((x) => x.lines.length);
  const all = cartSum(games.flatMap((x) => x.lines));
  const close = () => setOpen(false);
  const focusAfter = (sid: string, kind: string) =>
    requestAnimationFrame(() =>
      (
        document.querySelector<HTMLElement>(`.k-drawer [data-sid="${CSS.escape(sid)}"] [data-cd="${kind}"]`) ??
        document.querySelector<HTMLElement>(".k-drawer .x")
      )?.focus(),
    );
  return (
    <Drawer open={open} onOpenChange={setOpen} title="Your cart" className="cd-drawer" bare>
      <div className="cd">
        <div className="ed-head">
          <DrawerTitle asChild>
            <h2 id="cd-h">
              Your cart
              {all.count ? (
                <small className="muted">
                  {" "}
                  {all.count} item{all.count === 1 ? "" : "s"}
                </small>
              ) : null}
            </h2>
          </DrawerTitle>
          <DrawerClose className="x" aria-label="Close cart">
            ×
          </DrawerClose>
        </div>
        {!buys ? (
          <CantBuy />
        ) : games.length ? (
          games.map(({ g, lines }) => {
            const sum = cartSum(lines);
            return (
              <section
                key={g.id}
                className="cd-game"
                style={{ ["--acc" as string]: color(g.data.accent) }}
                aria-label={g.data.name}
              >
                <h3>
                  {g.data.icon ? <AdminIcon value={g.data.icon} className="h-ico" /> : null}
                  {g.data.name}
                </h3>
                <ul className="ledger o-list">
                  {lines.map((l) => (
                    <li key={l.r.id} data-sid={l.r.id} data-cd-game={g.data.slug}>
                      <span className="l-t">
                        {l.run ? (
                          l.r.data.title
                        ) : (
                          <Link href={routes.service(l.r.id)} onClick={close}>
                            {l.r.data.title}
                          </Link>
                        )}
                        {l.optText ? <small>{l.optText}</small> : null}
                      </span>
                      <span className="l-d" />
                      <b className="l-p">{l.p !== null ? pmoney(+(l.p * l.qty).toFixed(2), cur) : "Quote"}</b>
                      <span className="qty">
                        <button
                          type="button"
                          data-cd="dec"
                          aria-label={`Remove one ${l.r.data.title}`}
                          onClick={() => {
                            cartStep(g.data.slug, l, "dec");
                            focusAfter(l.r.id, "dec");
                          }}
                        >
                          −
                        </button>
                        <span>{l.qty}</span>
                        <button
                          type="button"
                          data-cd="inc"
                          aria-label={`Add one ${l.r.data.title}`}
                          disabled={!!l.run && l.qty >= seatsLeft(l.run)}
                          onClick={() => {
                            cartStep(g.data.slug, l, "inc");
                            focusAfter(l.r.id, "inc");
                          }}
                        >
                          +
                        </button>
                      </span>
                    </li>
                  ))}
                </ul>
                <div className="cd-foot">
                  <span>{totalText(sum)}</span>
                  <button
                    type="button"
                    className={btn("primary sm")}
                    data-checkout={g.data.slug}
                    onClick={() => openCheckout(g.data.slug)}
                  >
                    <Icon name="bag" size={16} /> Checkout
                  </button>
                </div>
              </section>
            );
          })
        ) : (
          <EmptyState
            title="Your cart is empty"
            text="Pick a game and add a service or a seat on a run."
            action={
              <Link className={btn("primary")} href={routes.games()} onClick={close}>
                Browse games
              </Link>
            }
          />
        )}
        {buys && games.length > 1 ? (
          <p className="muted cd-note">Each game is sent as its own order, so the right team gets it.</p>
        ) : null}
      </div>
    </Drawer>
  );
}
