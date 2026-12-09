"use client";
/* eslint-disable @next/next/no-img-element -- the admin's logo can be any URL; static export can't optimise it */
import Link from "next/link";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Icon } from "@/components/ui/Icon";
import { Button } from "@/components/ui/Button";
import { mediaUrl, safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import { currencies, pmoney } from "@/features/pricing/lib/money";
import { useCurrency, useCurrencyCode } from "@/features/cart/currency";
import { useCartInfo } from "@/features/cart/use-cart-info";
import { useCtx } from "@/features/auth/use-ctx";
import { useShell } from "@/features/catalog/use-shell";
import { MegaMenu } from "./MegaMenu";
import { GlobalSearch } from "./GlobalSearch";
import { AccountLinks } from "./AccountLinks";
import { MobileSheetMenu } from "./MobileSheetMenu";

/** Site header: games mega-menu, global search, currency, cart total, account menu, phone menu (legacy shell.js). */
const onScroll = (cb: () => void) => {
  window.addEventListener("scroll", cb, { passive: true });
  return () => window.removeEventListener("scroll", cb);
};
/** Solid header once the page has scrolled (legacy app.js scroll listener). */
const useScrolled = () => useSyncExternalStore(onScroll, () => window.scrollY > 20, () => false);

export function Header() {
  const scrolled = useScrolled();
  const shell = useShell();
  const ctx = useCtx();
  const s = shell.site;
  const curs = currencies(s);
  const cur = useCurrency(s);
  const setCur = useCurrencyCode((x) => x.set);
  const cart = useCartInfo();
  const [panel, setPanel] = useState<null | "mega" | "acct">(null);
  const megaBtn = useRef<HTMLButtonElement>(null);
  const acctBtn = useRef<HTMLButtonElement>(null);
  const megaRef = useRef<HTMLDivElement>(null);
  const acctRef = useRef<HTMLDivElement>(null);
  const openLogin = useUi((u) => u.openLogin);
  const setCartOpen = useUi((u) => u.setCart);
  const sheetOpen = useUi((u) => u.sheetOpen);
  const setSheet = useUi((u) => u.setSheet);
  const discord = safeUrl(s.discord);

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
          {s.logo ? <img src={mediaUrl(s.logo)} alt="" /> : null}
          <span>{s.brand || "Store"}</span>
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
          {curs.length > 1 && (
            <label className="cur-sel">
              <span className="sr">Currency</span>
              <select
                id="cur-sel"
                aria-label="Show prices in"
                value={cur.code}
                onChange={(e) => setCur(e.target.value)}
              >
                {curs.map((c) => (
                  <option key={c.code} value={c.code}>
                    {c.code}
                  </option>
                ))}
              </select>
            </label>
          )}
          <Link href={routes.section("rewards")}>Rewards</Link>
          <Link href={routes.track()}>Track order</Link>
          {discord && (
            <a className="hdr-dc" href={discord} target="_blank" rel="noopener" aria-label="Discord (opens a new tab)">
              <Icon name="chat" />
              <span>Discord</span>
            </a>
          )}
        </nav>
        <button
          type="button"
          className={cart.count ? "hdr-cart has" : "hdr-cart"}
          aria-label={cartLabel}
          onClick={() => setCartOpen(true)}
        >
          <Icon name="bag" size={20} />
          {cart.count > 0 && (
            <>
              <b className="cnt">{cart.count}</b>
              <span className="tot">{pmoney(cart.total, cur)}</span>
            </>
          )}
        </button>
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
              <span>Account</span>
            </button>
            <div ref={acctRef} className="acct-menu" id="acct-menu" hidden={panel !== "acct"}>
              <AccountLinks ctx={ctx} onPick={() => setPanel(null)} />
            </div>
          </div>
        ) : (
          <Button variant="primary" size="sm" className="sign-btn" onClick={() => openLogin("in")}>
            Sign in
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
          <span />
          <span />
          <span />
        </button>
        <div ref={megaRef} id="mega" className="mega" hidden={panel !== "mega"}>
          {panel === "mega" && <MegaMenu games={shell.games} onPick={() => setPanel(null)} />}
        </div>
      </div>
      <MobileSheetMenu shell={shell} ctx={ctx} cur={cur} curs={curs} onCur={setCur} />
    </header>
  );
}
