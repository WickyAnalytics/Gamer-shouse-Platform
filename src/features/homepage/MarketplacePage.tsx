import Link from "next/link";
import { routes } from "@/lib/routes";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { features } from "@/lib/features";

const KINDS = [
  { icon: "🪙", label: "Currency", text: "In-game gold and coins." },
  { icon: "🎒", label: "Items", text: "Gear, mounts and materials." },
  { icon: "👤", label: "Accounts", text: "Levelled, checked accounts." },
  { icon: "⚡", label: "Top-ups", text: "Game credit, added for you." },
  { icon: "🎁", label: "Gift cards", text: "Store and platform cards." },
];
const STEPS = [
  { a: "You pick", b: "Choose what you need from the house's own stock." },
  { a: "You pay first", b: "Checkout like any order. No pay-later." },
  { a: "The house delivers", b: "Our team hands it over and you track it live." },
];

/** Marketplace (Player 2). Closed until real stock exists (features.marketplace), so this page says so honestly:
 *  no listings, no prices, no fake offers. */
export function MarketplacePage() {
  return (
    <>
      <section className="hub-head ah-screen is-p2">
        <div className="wrap">
          <span className="ah-px is-p2">P2 · Marketplace</span>
          <h1 className="ah-display">Marketplace</h1>
          <p className="ah-lead">
            Coins, items and accounts, sold and delivered by the house itself. No sellers, no strangers.
          </p>
          {!features.marketplace ? (
            <div className="hub-cta">
              <span className="ah-btn is-soon">Coming soon</span>
              <Link className={btn("ghost")} href={routes.boosting()}>
                Go to Boosting <Icon name="arrow" size={16} />
              </Link>
            </div>
          ) : null}
        </div>
      </section>
      <section aria-labelledby="mk-what">
        <div className="wrap">
          <div className="ah-sec-head">
            <h2 id="mk-what" className="ah-h2">
              What it will sell
            </h2>
          </div>
          <ul className="mk-kinds">
            {KINDS.map((k) => (
              <li key={k.label} className="ah-cab is-p2">
                <span className="mk-ic" aria-hidden="true">
                  {k.icon}
                </span>
                <b>{k.label}</b>
                <small>{k.text}</small>
                <span className="ah-px">Soon</span>
              </li>
            ))}
          </ul>
        </div>
      </section>
      <section aria-labelledby="mk-how" className="alt">
        <div className="wrap">
          <div className="ah-sec-head">
            <h2 id="mk-how" className="ah-h2">
              How it will work
            </h2>
          </div>
          <ol className="mk-steps">
            {STEPS.map((s, i) => (
              <li key={s.a} className="ah-panel">
                <span className="ah-diamond is-p2">
                  <b>{i + 1}</b>
                </span>
                <h3 className="ah-h3">{s.a}</h3>
                <p className="ah-body">{s.b}</p>
              </li>
            ))}
          </ol>
        </div>
      </section>
    </>
  );
}
