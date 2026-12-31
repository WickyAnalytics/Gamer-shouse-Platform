"use client";
import Link from "next/link";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Icon } from "@/components/ui/Icon";
import { Button } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { currencies, pmoney } from "@/features/pricing/lib/money";
import { useCurrency, useCurrencyCode } from "@/features/cart/currency";
import { useCartInfo } from "@/features/cart/use-cart-info";
import { useCtx } from "@/features/auth/use-ctx";
import { useCanBuy } from "@/features/auth/use-me";
import { useShell } from "@/features/catalog/use-shell";
import { MegaMenu } from "./MegaMenu";
import { GlobalSearch } from "./GlobalSearch";
import { AccountLinks } from "./AccountLinks";
import { MobileSheetMenu } from "./MobileSheetMenu";
import { Bell } from "@/features/notifications/Bell";

/** Brand name in two colours: first word violet (boosting), the rest blue (market). */
function Wordmark({ text }: { text: string }) {
  const i = text.indexOf(" ");
  if (i < 0) return <span className="bw1">{text}</span>;
  return (
    <span>
      <span className="bw1">{text.slice(0, i)}</span>
      <span className="bw2">{text.slice(i)}</span>
    </span>
  );
}

/** Site header: logo, games mega-menu, global search, Track, cart, profile icon (account menu) and the menu icon that
 *  opens the side panel with the Menu and Settings tabs (currency lives there now). */
const onScroll = (cb: () => void) => {
  window.addEventListener("scroll", cb, { passive: true });
  return () => window.removeEventListener("scroll", cb);
};
/** Solid header once the page has scrolled (legacy app.js scroll listener). */
const useScrolled = () =>
  useSyncExternalStore(
    onScroll,
    () => window.scrollY > 20,
    () => false,
  );

/** `logo` is the animated house mark, rendered on the server by the root layout so its drawing code stays out of the
 *  browser bundle. */
export function Header({ logo }: { logo?: React.ReactNode }) {
  const scrolled = useScrolled();
  const shell = useShell();
  const ctx = useCtx();
  const s = shell.site;
  const curs = currencies(s);
  const cur = useCurrency(s);
  const setCur = useCurrencyCode((x) => x.set);
  const cart = useCartInfo();
  const buys = useCanBuy();
  const [panel, setPanel] = useState<null | "mega" | "acct">(null);
  const megaBtn = useRef<HTMLButtonElement>(null);
  const acctBtn = useRef<HTMLButtonElement>(null);
  const megaRef = useRef<HTMLDivElement>(null);
  const acctRef = useRef<HTMLDivElement>(null);
  const openLogin = useUi((u) => u.openLogin);
  const setCartOpen = useUi((u) => u.setCart);
  const sheetOpen = useUi((u) => u.sheetOpen);
  const setSheet = useUi((u) => u.setSheet);

  // close the popovers: outside click, Escape (focus back on the button), focus leaving them (Tab)
  useEffect(() => {
    if (!panel) return;
    const inside = (t: EventTarget | null) =>
      [megaBtn, acctBtn, megaRef, acctRef].some((r) => r.current?.contains(t as Node));
    const onDown = (e: PointerEvent) => !inside(e.target) && setPanel(null);
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      (panel === "mega" ? megaBtn : acctBtn).current?.focus();
      setPanel(null);
      e.preventDefault();
    };
    const onFocus = (e: FocusEvent) => !inside(e.target) && setPanel(null);
    document.addEventListener("pointerdown", onDown);
    document.addEventListener("keydown", onKey);
    document.addEventListener("focusin", onFocus);
    return () => {
      document.removeEventListener("pointerdown", onDown);
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("focusin", onFocus);
    };
  }, [panel]);
  useEffect(() => {
    if (panel === "acct") acctRef.current?.querySelector<HTMLElement>("a,button")?.focus();
  }, [panel]);

  const cartLabel = cart.count
    ? `Cart: ${cart.count} ${cart.count === 1 ? "item" : "items"}, ${pmoney(cart.total, cur)}`
    : "Cart is empty";
  return (
    <header className={scrolled ? "top scrolled" : "top"}>
      <div className="wrap bar" id="nav">
        <Link className="brand" href={routes.home()}>
          {logo}
          <Wordmark text={s.brand || "Store"} />
        </Link>
        <button
          ref={megaBtn}
          type="button"
          className="hdr-games"
          id="mega-btn"
          aria-expanded={panel === "mega"}
          aria-controls="mega"
          onClick={() => setPanel(panel === "mega" ? null : "mega")}
        >
          <Icon name="bag" />
          <span>Games</span>
          <i className="chev" aria-hidden="true" />
        </button>
        <GlobalSearch shell={shell} admin={ctx.admin} cur={cur} />
        <nav className="nav hdr-nav" id="nav-links" aria-label="Main">
          <Link className="hdr-track" href={routes.track()}>
            Track order
          </Link>
        </nav>
        {buys ? (
          <button
            type="button"
            className={cart.count ? "hdr-cart has" : "hdr-cart"}
            aria-label={cartLabel}
            onClick={() => setCartOpen(true)}
          >
            <Icon name="cart" size={22} />
            {cart.count > 0 && (
              <>
                <b className="cnt">{cart.count}</b>
                <span className="tot">{pmoney(cart.total, cur)}</span>
              </>
            )}
          </button>
        ) : null}
        {ctx.signed && <Bell />}
        {ctx.signed ? (
          <div className="acct">
            <button
              ref={acctBtn}
              type="button"
              className="acct-pill"
              id="acct-btn"
              aria-expanded={panel === "acct"}
              aria-controls="acct-menu"
              onClick={() => setPanel(panel === "acct" ? null : "acct")}
            >
              <i>{(ctx.initial || "U").slice(0, 1).toUpperCase()}</i>
              <span className="sr">Account</span>
            </button>
            <div ref={acctRef} className="acct-menu" id="acct-menu" hidden={panel !== "acct"}>
              <AccountLinks ctx={ctx} onPick={() => setPanel(null)} />
            </div>
          </div>
        ) : (
          <Button variant="ghost" size="sm" className="sign-btn hdr-ic" onClick={() => openLogin("in")}>
            <Icon name="user" size={22} />
            <span className="sr">Sign in</span>
          </Button>
        )}
        <button
          id="menu-btn"
          type="button"
          aria-label="Menu"
          aria-controls="sheet"
          aria-expanded={sheetOpen}
          onClick={() => setSheet(true)}
        >
          <Icon name="menu" size={22} />
        </button>
        <div ref={megaRef} id="mega" className="mega" hidden={panel !== "mega"}>
          {panel === "mega" && <MegaMenu games={shell.games} onPick={() => setPanel(null)} />}
        </div>
      </div>
      <MobileSheetMenu shell={shell} ctx={ctx} cur={cur} curs={curs} onCur={setCur} />
    </header>
  );
}
