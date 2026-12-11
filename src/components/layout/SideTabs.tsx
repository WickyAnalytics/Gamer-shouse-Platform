"use client";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { routes } from "@/lib/routes";
import { features } from "@/lib/features";

// Staff and checkout screens keep their full width: no edge tabs there.
const HIDE = [
  "/dashboard",
  "/hub",
  "/admin",
  "/pages",
  "/design",
  "/roles",
  "/support",
  "/checkout",
  "/login",
  "/signup",
  "/two-factor",
];

/** The two worlds as tabs on the screen edges: Player 1 BOOSTING (start edge, violet) and Player 2 MARKET (end edge,
 *  blue). They slide in when a page opens. MARKET stays a "Soon" label until the marketplace is switched on.
 *  Below 1300 px the same two worlds are the mode cards at the top of the menu panel. */
export function SideTabs() {
  const path = usePathname() || "/";
  if (HIDE.some((p) => path === p || path.startsWith(`${p}/`))) return null;
  return (
    <nav className="side-tabs" aria-label="Shop sections">
      <Link className="side-tab side-boost" href={routes.boosting()}>
        <span className="ah-px is-p1" aria-hidden="true">
          P1
        </span>
        <span className="side-tx">Boosting</span>
      </Link>
      {features.marketplace ? (
        <Link className="side-tab side-market" href={routes.marketplace()}>
          <span className="ah-px is-p2" aria-hidden="true">
            P2
          </span>
          <span className="side-tx">Market</span>
        </Link>
      ) : (
        <Link className="side-tab side-market is-soon" href={routes.marketplace()}>
          <span className="ah-px is-p2" aria-hidden="true">
            P2
          </span>
          <span className="side-tx">Market</span>
          <small className="ah-px">Soon</small>
        </Link>
      )}
    </nav>
  );
}
