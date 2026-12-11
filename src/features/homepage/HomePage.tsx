"use client";
import Link from "next/link";
import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { routes } from "@/lib/routes";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import type { PageSeed } from "@/features/catalog/use-view";
import { MOVED } from "./lib/sections";
import { HubSections, useHub } from "./hub";
import { Hero, Promo } from "./sections/Hero";
import { How, Protection, Values } from "./sections/Lists";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { Faq, Reviews } from "./sections/People";

/** The home page's own sections. Everything else lives on the Boosting and All games pages. */
function useHomeSections(seed: PageSeed, mark?: React.ReactNode) {
  const { v, ctx, st, s, discord } = useHub(seed);
  const map: Record<string, () => React.ReactNode> = {
    promo: () => <Promo s={s} />,
    hero: () => <Hero s={s} mark={mark} />,
    values: () => <Values s={s} />,
    protection: () => (
      <Protection s={s} guaranteePage={rowsOf(st, "page").some((r) => r.visible && r.data.slug === "guarantee")} />
    ),
    how: () => <How s={s} />,
    reviews: () => <Reviews st={st} ctx={ctx} reviews={v.reviews} s={s} />,
    faq: () => <Faq st={st} ctx={ctx} />,
    help: () => <Help discord={discord} />,
  };
  return { s, admin: ctx.admin, map };
}

/** Old home anchors (#games, #contact, …) now live on other pages: send them there. #faq, #how, #reviews stay. */
function useMovedAnchors() {
  const router = useRouter();
  useEffect(() => {
    const go = () => {
      const k = window.location.hash.slice(1);
      const alias = k === "team" ? "teams" : k;
      const page = MOVED[alias as keyof typeof MOVED];
      if (page === "games") router.replace(routes.games());
      else if (page === "boosting") router.replace(routes.boosting(k));
    };
    go();
    window.addEventListener("hashchange", go);
    return () => window.removeEventListener("hashchange", go);
  }, [router]);
}

/** The home page: kept short on purpose. Select your mode, quick order, popular, how it works, reviews, FAQ, help. */
export function HomePage({ seed, mark }: { seed: PageSeed; mark?: React.ReactNode }) {
  const { s, admin, map } = useHomeSections(seed, mark);
  useMovedAnchors();
  return <HubSections page="home" s={s} admin={admin} map={map} />;
}

/** Help strip at the bottom of the home page: real ways to reach a person. */
function Help({ discord }: { discord: string }) {
  return (
    <section id="help" className="help-strip">
      <div className="wrap">
        <div className="ah-panel help-in">
          <div>
            <h2 className="ah-h3">Need a hand?</h2>
            <p className="ah-body">Ask us before you order, or check where your order is.</p>
          </div>
          <div className="hub-cta">
            <button type="button" className={btn("primary")} data-open-chat="human">
              <Icon name="chat" /> Chat with us
            </button>
            {discord ? (
              <a className={btn("ghost")} href={discord} target="_blank" rel="noopener">
                Discord
              </a>
            ) : null}
            <Link className={btn("ghost")} href={routes.track()}>
              Track an order
            </Link>
          </div>
        </div>
      </div>
    </section>
  );
}
