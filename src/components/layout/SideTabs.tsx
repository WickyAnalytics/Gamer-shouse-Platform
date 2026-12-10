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

/** The two worlds as tabs on the screen edges: BOOSTING (left, violet) and MARKET (right, blue).
 *  They slide in when a page opens. MARKET stays a "Soon" label until the marketplace is switched on. */
export function SideTabs() {
  const path = usePathname() || "/";
  if (HIDE.some((p) => path === p || path.startsWith(`${p}/`))) return null;
  return (
    <nav className="side-tabs" aria-label="Shop sections">
      <Link className="side-tab side-boost" href={routes.section("games")}>
        <span className="side-tx">Boosting</span>
      </Link>
      {features.marketplace ? (
        <Link className="side-tab side-market" href={routes.home()}>
          <span className="side-tx">Market</span>
        </Link>
      ) : (
        <span className="side-tab side-market is-soon" aria-disabled="true">
          <span className="side-tx">Market</span>
          <small>Soon</small>
        </span>
      )}
    </nav>
  );
}
