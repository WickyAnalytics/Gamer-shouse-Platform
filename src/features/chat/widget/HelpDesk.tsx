"use client";
import Link from "next/link";
import { useId, useState } from "react";
import { btn } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import { rowsOf } from "@/features/catalog/lib/catalog";
import type { Store } from "@/features/catalog/use-store";

// The help-center front of the support chat: a Home screen with guided topics and a searchable Help
// list. It only links to pages and hands over to the existing chat; it never talks to the chat server.

export type View = "home" | "help" | "chat";
type Topic = "boosting" | "marketplace" | "orders";
type Act = { label: string; href: string } | { label: string; ask: string } | { label: string; agent: true };
type Article = { id: string; topic: Topic | "faq"; q: string; a: string; act?: Act };

export const TOPICS: { id: Topic; name: string; blurb: string }[] = [
  { id: "boosting", name: "Boosting", blurb: "Ordering a boost, prices and how it works" },
  { id: "marketplace", name: "Marketplace", blurb: "Buying from sellers, and selling" },
  { id: "orders", name: "My orders", blurb: "Track an order, see your orders, get help with one" },
];

/** Only what the site really does today: pay first, order codes, the track page, a closed marketplace. */
function articles(signedIn: boolean): Article[] {
  return [
    {
      id: "b-how",
      topic: "boosting",
      q: "How do I order a boost?",
      a: "Pick a game, open a service and choose your options. The price updates as you pick. Pay at checkout and the team starts after the payment comes through.",
      act: { label: "Browse boosting", href: routes.boosting() },
    },
    {
      id: "b-price",
      topic: "boosting",
      q: "How is the price set?",
      a: "Every price is set by Gamer's House for the options you pick. You see the full total before you pay. Some services have no fixed price: ask us and we quote it here in the chat.",
      act: { label: "Ask for a price", ask: "Hi! Could you give me a price for " },
    },
    {
      id: "b-pay",
      topic: "boosting",
      q: "Do I pay before or after?",
      a: "You pay first, at checkout. Work on your order starts once the payment is confirmed.",
    },
    {
      id: "b-ask",
      topic: "boosting",
      q: "I have another question about a boost",
      a: "Write to us and a member of the team answers here.",
      act: { label: "Ask about a boost", ask: "Hi! I have a question about a boost: " },
    },
    {
      id: "m-open",
      topic: "marketplace",
      q: "Is the marketplace open?",
      a: "Not yet. Coins, items, accounts and top-ups from sellers will be listed there when it opens. Until then, boosting is open.",
      act: { label: "See the marketplace", href: routes.marketplace() },
    },
    {
      id: "m-sell",
      topic: "marketplace",
      q: "I want to sell on Gamer's House",
      a: "Selling is not open yet. Tell us what you want to sell and we will get back to you.",
      act: { label: "Message the team", ask: "Hi! I would like to sell on the marketplace. I sell: " },
    },
    {
      id: "o-track",
      topic: "orders",
      q: "Track an order",
      a: "Open the private link you got when you ordered, or sign in. The order code alone shows the game, the stage and the dates.",
      act: { label: "Track an order", href: routes.track() },
    },
    signedIn
      ? {
          id: "o-all",
          topic: "orders",
          q: "See all my orders",
          a: "Your account lists every order placed while you were signed in.",
          act: { label: "Open my account", href: routes.account() },
        }
      : {
          id: "o-all",
          topic: "orders",
          q: "See all my orders",
          a: "Sign in to see every order placed with your account. An order placed as a guest opens with its private link, or after you sign in with the e-mail you ordered with.",
          act: { label: "Sign in", href: routes.login() },
        },
    {
      id: "o-help",
      topic: "orders",
      q: "I have a problem with an order",
      a: "Tell us the order code and what went wrong. A member of the team picks it up.",
      act: { label: "Talk to a live agent", agent: true },
    },
  ];
}

/** The site's own questions (the FAQ an admin keeps on the home page), visible ones only. */
function siteFaq(store: Store | undefined): Article[] {
  return rowsOf({ items: store?.catalog.items ?? [] }, "faq")
    .filter((r) => (r as { visible?: boolean }).visible !== false)
    .map((r) => ({
      id: "f-" + r.id,
      topic: "faq" as const,
      q: String(r.data.question ?? ""),
      a: String(r.data.answer ?? ""),
    }))
    .filter((x) => x.q && x.a);
}

export type Go = { toChat: (ask?: string) => void; toAgent: () => void; close: () => void };

function ActButton({ act, go }: { act: Act; go: Go }) {
  if ("href" in act)
    return (
      <Link className={btn("ghost sm")} href={act.href} onClick={go.close}>
        {act.label}
      </Link>
    );
  return (
    <button
      type="button"
      className={btn("ghost sm")}
      onClick={() => ("agent" in act ? go.toAgent() : go.toChat(act.ask))}
    >
      {act.label}
    </button>
  );
}

function Answers({ list, go }: { list: Article[]; go: Go }) {
  return (
    <ul className="hd-qs">
      {list.map((x) => (
        <li key={x.id}>
          <details className="hd-q">
            <summary>{x.q}</summary>
            <p dir="auto">{x.a}</p>
            {x.act ? <ActButton act={x.act} go={go} /> : null}
          </details>
        </li>
      ))}
    </ul>
  );
}

export function HelpHome({ signedIn, go, toHelp }: { signedIn: boolean; go: Go; toHelp: () => void }) {
  const [topic, setTopic] = useState<Topic | null>(null);
  const t = TOPICS.find((x) => x.id === topic);
  if (t)
    return (
      <div className="hd-body">
        <button type="button" className="hd-back linkish" onClick={() => setTopic(null)}>
          ‹ All topics
        </button>
        <h3 className="hd-h">{t.name}</h3>
        <Answers list={articles(signedIn).filter((x) => x.topic === t.id)} go={go} />
        <button type="button" className="hd-agent" onClick={go.toAgent}>
          <b>Still stuck? Talk to a live agent</b>
          <small>A member of the team answers here</small>
        </button>
      </div>
    );
  return (
    <div className="hd-body">
      <p className="hd-hi">
        <span className="ah-pixel">Hi there</span>
        <b>How can we help?</b>
      </p>
      <button type="button" className="hd-agent" onClick={go.toAgent}>
        <b>Talk to a live agent</b>
        <small>Send us a message: a member of the team answers here</small>
      </button>
      <button type="button" className="hd-search-btn" onClick={toHelp}>
        Search for help
      </button>
      <h3 className="hd-h">Pick a topic</h3>
      <ul className="hd-topics">
        {TOPICS.map((x) => (
          <li key={x.id}>
            <button type="button" onClick={() => setTopic(x.id)}>
              <b>{x.name}</b>
              <small>{x.blurb}</small>
            </button>
          </li>
        ))}
      </ul>
    </div>
  );
}

export function HelpSearch({ store, signedIn, go }: { store: Store | undefined; signedIn: boolean; go: Go }) {
  const [q, setQ] = useState("");
  const id = useId();
  const all = [...articles(signedIn), ...siteFaq(store)];
  const words = q.toLowerCase().split(/\s+/).filter(Boolean);
  const hit = (x: Article) => words.every((w) => (x.q + " " + x.a).toLowerCase().includes(w));
  const groups: { name: string; list: Article[] }[] = [
    ...TOPICS.map((t) => ({ name: t.name, list: all.filter((x) => x.topic === t.id && hit(x)) })),
    { name: "Questions", list: all.filter((x) => x.topic === "faq" && hit(x)) },
  ].filter((g) => g.list.length);
  return (
    <div className="hd-body">
      <label className="sr-only" htmlFor={id}>
        Search for help
      </label>
      <input
        id={id}
        className="hd-search"
        type="search"
        placeholder="Search for help"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        autoComplete="off"
      />
      <p className="sr-only" aria-live="polite">
        {groups.reduce((n, g) => n + g.list.length, 0)} answers
      </p>
      {groups.length ? (
        groups.map((g) => (
          <section key={g.name} className="hd-group" aria-label={g.name}>
            <h3 className="hd-h">{g.name}</h3>
            <Answers list={g.list} go={go} />
          </section>
        ))
      ) : (
        <p className="muted">No answer matches. Ask a live agent instead.</p>
      )}
      <button type="button" className="hd-agent" onClick={go.toAgent}>
        <b>Talk to a live agent</b>
        <small>A member of the team answers here</small>
      </button>
    </div>
  );
}

export function HelpTabs({ view, set, unread }: { view: View; set: (v: View) => void; unread: boolean }) {
  const tabs: [View, string][] = [
    ["home", "Home"],
    ["help", "Help"],
    ["chat", "Messages"],
  ];
  return (
    <nav className="hd-tabs" aria-label="Chat sections">
      {tabs.map(([v, label]) => (
        <button key={v} type="button" aria-current={view === v ? "page" : undefined} onClick={() => set(v)}>
          <span className={`hd-ico hd-ico-${v}`} aria-hidden="true" />
          {label}
          {v === "chat" && unread && view !== "chat" ? (
            <span className="hd-dot">
              <span className="sr-only">(open conversation)</span>
            </span>
          ) : null}
        </button>
      ))}
    </nav>
  );
}
