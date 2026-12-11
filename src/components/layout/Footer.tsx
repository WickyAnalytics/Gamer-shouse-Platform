"use client";
/* eslint-disable @next/next/no-img-element -- admin-set emblem URL; static export can't optimise it */
import Link from "next/link";
import { mediaUrl, safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { pairs } from "@/features/catalog/lib/catalog";
import { useShell } from "@/features/catalog/use-shell";
import { useStore } from "@/features/catalog/use-store";
import { Button } from "@/components/ui/Button";
import { PayChips } from "@/features/payments/PayChips";
import { openCookieSettings } from "./CookieBanner";
import { popularGames } from "./GameTile";

function Links({ list }: { list: string[] | undefined }) {
  return pairs(list).map((x, i) => {
    const u = safeUrl(x.b);
    if (!u) return null;
    return /^https?:/i.test(u) ? (
      <a key={i} href={u} target="_blank" rel="noopener">
        {x.a}
      </a>
    ) : (
      <a key={i} href={u}>
        {x.a}
      </a>
    );
  });
}

/** Site footer (legacy render.renderFooter). `mark` is the house mark, drawn on the server by the root layout (keeps its
 *  code out of the bundle); it shows when Site settings has no footer emblem. */
export function Footer({ mark }: { mark?: React.ReactNode }) {
  const shell = useShell();
  const payConfig = useStore().data?.payConfig;
  const s = shell.site;
  const em = mediaUrl(s.emblem);
  const discord = safeUrl(s.discord);
  const legal = shell.footerPages.length + pairs(s.legal_links).filter((x) => safeUrl(x.b)).length;
  const socials = pairs(s.socials).filter((x) => safeUrl(x.b)).length;
  return (
    <footer id="footer">
      <div className="wrap foot-cols">
        <div className="foot-brand">
          {em ? <img className="foot-emblem" src={em} alt={s.brand ?? ""} loading="lazy" /> : mark}
          <div>
            <b>{s.brand}</b>
            <p className="muted">{s.disclaimer}</p>
          </div>
        </div>
        <nav aria-label="Games">
          <h3>Games</h3>
          {popularGames(shell.games.filter((g) => g.visible))
            .slice(0, 6)
            .map((g) => (
              <Link key={g.id} href={routes.game(g.data.slug)}>
                {g.data.name}
              </Link>
            ))}
          <Link href={routes.section("games")}>All games</Link>
        </nav>
        <nav aria-label="Help">
          <h3>Help</h3>
          <Link href={routes.section("how")}>How it works</Link>
          <Link href={routes.section("faq")}>FAQ</Link>
          <Link href={routes.track()}>Track order</Link>
          <Link href={routes.section("contact")}>Custom request</Link>
          <Link href={routes.section("rewards")}>Rewards</Link>
        </nav>
        <nav aria-label="Legal">
          <h3>Legal</h3>
          {shell.footerPages.map((p) => (
            <Link key={p.slug} href={routes.page(p.slug)}>
              {p.title}
            </Link>
          ))}
          <Links list={s.legal_links} />
          {!legal && <span className="muted">Terms and policies are coming soon.</span>}
          <Button variant="link" className="quiet" onClick={openCookieSettings}>
            Cookie settings
          </Button>
        </nav>
        <nav aria-label="Follow us">
          <h3>Follow us</h3>
          {socials ? (
            <Links list={s.socials} />
          ) : discord ? (
            <a href={discord} target="_blank" rel="noopener">
              Discord
            </a>
          ) : null}
        </nav>
      </div>
      <div className="wrap foot-bottom">
        <PayChips cfg={payConfig} typed={s.payment_methods} />
        <span className="muted">
          © {new Date().getFullYear()} {s.brand || ""}
        </span>
        <Link href={routes.login()} id="admin-link" className="quiet">
          Sign in
        </Link>
      </div>
    </footer>
  );
}
