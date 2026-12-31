"use client";
import { RoleGate } from "@/features/auth/RoleGate";
import { routes } from "@/lib/routes";
import { useState } from "react";
import {
  Accordion,
  AutoBadge,
  Avatar,
  Badge,
  Button,
  Card,
  Chip,
  EmptyState,
  Icon,
  PriceBox,
  Progress,
  RatingStars,
  Skeleton,
  Stepper,
  Tooltip,
} from "@/components/ui";
import { TabBar } from "@/components/ui/Tabs";
import { Dialog } from "@/components/ui/Dialog";
import { Drawer } from "@/components/ui/Drawer";
import { toast } from "@/components/ui/Toast";
import { JellyMark } from "@/components/brand/HouseMark";
import { HotFlame } from "@/components/brand/HotFlame";
import { features } from "@/lib/features";
import { money } from "@/features/pricing";

type Swatch = { name: string; v: string; hex: string; use: string };
const COLOURS: Array<{ group: string; note: string; items: Swatch[] }> = [
  {
    group: "Player 1 · Boosting (left)",
    note: "Violet. Everything that belongs to boosting: the left glow, the BOOSTING tab, boosting cards and tags.",
    items: [
      { name: "P1", v: "--p1", hex: "#7a4bc8", use: "fills · white text 5.73:1" },
      { name: "P1 deep", v: "--p1-deep", hex: "#5b2ba0", use: "pressed, gradient end · white 9.14:1" },
      { name: "P1 light", v: "--p1-hi", hex: "#b79bf3", use: "text and lines on dark · 7.40:1" },
    ],
  },
  {
    group: "Player 2 · Marketplace (right)",
    note: "Blue. Everything that belongs to the marketplace: the right glow, the MARKET tab, offer cards.",
    items: [
      { name: "P2", v: "--p2", hex: "#3a6cc4", use: "fills · white text 5.09:1" },
      { name: "P2 deep", v: "--p2-deep", hex: "#2a57a8", use: "pressed, gradient end · white 6.94:1" },
      { name: "P2 light", v: "--p2-hi", hex: "#8fb0f5", use: "text and lines on dark · 7.97:1" },
    ],
  },
  {
    group: "Action and neon",
    note: "Gold is for the ONE most important button on a screen. Neon is for outlines and tiny moments, never big areas.",
    items: [
      { name: "Gold (CTA)", v: "--cta", hex: "#ffd23f", use: "main button · ink text 13.44:1" },
      { name: "Slate", v: "--slate", hex: "#232836", use: "secondary buttons · text 12.48:1" },
      { name: "Arcade cyan", v: "--neon-cyan", hex: "#2ee6ff", use: "focus, NEW, bezels · 11.41:1 · ink on it" },
      { name: "Hot magenta", v: "--neon-magenta", hex: "#ff3d9a", use: "HOT, SALE · 5.25:1 · ink on it, never white" },
    ],
  },
  {
    group: "Surfaces and text",
    note: "Obsidian base, slate panels, ink outlines. Contrast measured on the panel colour.",
    items: [
      { name: "Base", v: "--surface-0", hex: "#0b0d14", use: "page" },
      { name: "Panel", v: "--surface-1", hex: "#171a29", use: "cards, dialogs" },
      { name: "Panel raised", v: "--surface-2", hex: "#22263a", use: "inputs, hover" },
      { name: "Line", v: "--line", hex: "#2f3450", use: "dividers, idle borders" },
      { name: "Ink", v: "--ink", hex: "#0b0d14", use: "sticker outlines, hard shadows" },
      { name: "Text", v: "--text-1", hex: "#edebf7", use: "14.66:1" },
      { name: "Muted text", v: "--text-2", hex: "#b9bdd0", use: "9.25:1" },
      { name: "Label text", v: "--text-3", hex: "#9fa4bd", use: "small caps · 7.00:1" },
    ],
  },
  {
    group: "Status",
    note: "Order states and messages. Unchanged.",
    items: [
      { name: "Success", v: "--ok", hex: "#3ef2b0", use: "11.95:1" },
      { name: "Pending", v: "--s-pending", hex: "#f5a524", use: "status dot and label" },
      { name: "In progress", v: "--s-progress", hex: "#4d9bff", use: "status dot and label" },
      { name: "Danger", v: "--danger", hex: "#ff6b6b", use: "6.22:1" },
    ],
  },
];

const SHADOWS: Array<[string, string]> = [
  ["--sh-key", "buttons (a key that goes down)"],
  ["--sh-sticker-sm", "panels, forms"],
  ["--sh-sticker", "cards"],
  ["--sh-sticker-lg", "hover, hero blocks"],
];

/** Design system page (/design): the Arcade House style board, then the components the live pages use today. */
export function DesignPage() {
  return (
    <RoleGate path={routes.design()} title="Design system">
      <Design />
    </RoleGate>
  );
}

function Design() {
  const [aTab, setATab] = useState("boost");
  const [aChip, setAChip] = useState("Piloted");
  const [coin, setCoin] = useState(0);
  const [tab, setTab] = useState<"a" | "b" | "c">("a");
  const [chip, setChip] = useState("All");
  const [qty, setQty] = useState(2);
  const [modal, setModal] = useState(false);
  const [drawer, setDrawer] = useState(false);
  return (
    <div className="wrap ds ahb">
      <header className="ahb-hero ah-screen">
        <p className="ah-caps">Gamers House design system · Arcade House</p>
        <h1 className="ah-stripes">Select your mode</h1>
        <p className="ah-lead">
          One house, two worlds: <b className="ahb-p1">Boosting on the left</b>,{" "}
          <b className="ahb-p2">Marketplace on the right</b>. Neon on dark, chunky stickers, a bit goofy, and always
          clear about price, payment and what happens next.
        </p>
      </header>

      <section aria-labelledby="ds-idea">
        <h2 id="ds-idea" className="ah-h2">
          The big idea
        </h2>
        <p className="ah-body ahb-note">
          Left is Player 1, right is Player 2, home is the house in the middle. The same split repeats in the page
          glows, the edge tabs, the home hero and the colour of every card, tag and tab.
        </p>
        <div className="ah-mode ah-screen">
          <div className="ah-mode-side is-p1">
            <span className="ah-px is-p1">P1</span>
            <h3>Boosting</h3>
            <p>Real players level, rank and farm for you. Pay first, track every step.</p>
            <a className="ah-btn is-cta" href="#ds-buttons">
              Pick a game
            </a>
          </div>
          <span className="ah-mode-house" aria-hidden="true">
            <JellyMark size={52} />
          </span>
          <div className="ah-mode-side is-p2">
            <span className="ah-px is-p2">P2</span>
            <h3>Market</h3>
            <p>Coins, items and accounts sold by the house, with buyer protection.</p>
            {features.marketplace ? (
              <a className="ah-btn is-p2" href="#ds-buttons">
                Browse the market
              </a>
            ) : (
              <span className="ah-btn is-soon">Coming soon</span>
            )}
          </div>
        </div>
      </section>

      <section aria-labelledby="ds-colour">
        <h2 id="ds-colour" className="ah-h2">
          Colour
        </h2>
        {COLOURS.map((g) => (
          <div key={g.group} className="ahb-group">
            <h3 className="ah-h3">{g.group}</h3>
            <p className="ah-body ahb-note">{g.note}</p>
            <ul className="ahb-sws">
              {g.items.map((s) => (
                <li key={s.v}>
                  <span className="ahb-sw" style={{ background: `var(${s.v})` }} />
                  <b>{s.name}</b>
                  <code>
                    {s.v} · {s.hex}
                  </code>
                  <small>{s.use}</small>
                </li>
              ))}
            </ul>
          </div>
        ))}
      </section>

      <section aria-labelledby="ds-type">
        <h2 id="ds-type" className="ah-h2">
          Type
        </h2>
        <div className="ahb-type">
          <p className="ah-display">Lilita One · titles</p>
          <p className="ah-stripes is-cyan" aria-hidden="true">
            Speed stripes
          </p>
          <p className="ah-body ahb-note">
            Speed stripes are for one or two big display words per page, never sentences.
          </p>
          <p className="ah-h3">Fredoka · buttons, labels, card titles</p>
          <p className="ah-lead">Fredoka lead · one line that sells the section.</p>
          <p className="ah-body">
            DM Sans · body text, descriptions, FAQ answers and anything longer than a sentence. 16 px, line height 1.6.
          </p>
          <p className="ahb-row">
            <span className="ah-px">Silkscreen</span>
            <span className="ah-px is-p1">P1</span>
            <span className="ah-px is-p2">P2</span>
            <span className="ah-px is-lv">LV 3</span>
            <span className="ah-body ahb-note">Pixel face: tiny labels and scoreboard numbers only.</span>
          </p>
          <p className="ah-caps">Small caps label · Fredoka 12 px, tracked</p>
        </div>
      </section>

      <section aria-labelledby="ds-shape">
        <h2 id="ds-shape" className="ah-h2">
          Shape and depth
        </h2>
        <p className="ah-body ahb-note">
          Cut-out stickers: a 2.5 px ink outline and a hard offset shadow with no blur. Radii: 6 tags · 14 fields · 20
          cards · pill buttons and tabs.
        </p>
        <div className="ahb-row">
          {SHADOWS.map(([v, use]) => (
            <span key={v} className="ahb-depth" style={{ boxShadow: `var(${v})` }}>
              <code>{v}</code>
              <small>{use}</small>
            </span>
          ))}
          <span className="ahb-depth" style={{ boxShadow: "var(--bezel-cyan), var(--sh-sticker)" }}>
            <code>--bezel-cyan</code>
            <small>cabinet screen line</small>
          </span>
        </div>
      </section>

      <section aria-labelledby="ds-buttons-h" id="ds-buttons">
        <h2 className="ah-h2" id="ds-buttons-h">
          Buttons
        </h2>
        <p className="ah-body ahb-note">
          One shape for the whole site. Gold only for the single most important action on a screen. Press it: the key
          squashes down and springs back.
        </p>
        <div className="ahb-row">
          <button type="button" className="ah-btn is-cta">
            Add to cart
          </button>
          <button type="button" className="ah-btn">
            Secondary
          </button>
          <button type="button" className="ah-btn is-p1">
            Boosting
          </button>
          <button type="button" className="ah-btn is-p2">
            Market
          </button>
          <button type="button" className="ah-btn is-sm">
            Small
          </button>
          <button type="button" className="ah-btn" disabled>
            Disabled
          </button>
        </div>
        <div className="ahb-row">
          <button type="button" className="ah-btn is-cta is-lg">
            Pay now <span className="ah-px">Insert coin</span>
          </button>
          <span className="ah-body ahb-note">
            A playful label is fine only when the real action is written next to it.
          </span>
        </div>
      </section>

      <section aria-labelledby="ds-cards">
        <h2 id="ds-cards" className="ah-h2">
          Arcade cabinet cards
        </h2>
        <p className="ah-body ahb-note">
          Key cards (games, services, offers) get the chunky outline, the hard shadow and a thin neon line inside, like
          a cabinet screen. The colour says which world they belong to. The cards below are examples on this page only.
        </p>
        <div className="ahb-cards">
          <a className="ah-cab is-p1" href="#ds-cards">
            <span className="ah-cab-top">
              <span className="ah-px is-p1">P1 · Boosting</span>
              <span className="ah-px">Example</span>
            </span>
            <b className="ah-h3">Rank boost</b>
            <span className="ah-body ahb-note">Pick your current and target rank. A real player does the games.</span>
            <span className="ah-cab-foot">
              <span className="ah-price">
                <small>from</small>
                {money(35)}
              </span>
              <span className="ah-btn is-sm">View</span>
            </span>
          </a>
          <a className="ah-cab" href="#ds-cards">
            <span className="ahb-game">
              <span className="ah-diamond is-lg">
                <span>Ab</span>
              </span>
              <span>
                <b className="ah-h3">A game</b>
                <span className="ahb-row">
                  <span className="ah-px is-new">New</span>
                  <span className="ah-px">Example</span>
                </span>
              </span>
            </span>
            <span className="ah-body ahb-note">
              Game tile: monogram on a diamond emblem until real art is uploaded.
            </span>
          </a>
          <div className="ah-cab is-p2">
            <span className="ah-cab-top">
              <span className="ah-px is-p2">P2 · Market</span>
              <span className="ah-px">Example</span>
            </span>
            <b className="ah-h3">Offer card</b>
            <span className="ah-body ahb-note">Price and delivery time always visible. Sold by the house.</span>
            <span className="ah-cab-foot">
              <span className="ah-score">
                {money(12)}
                <small>each</small>
              </span>
              <span className="ah-caps">Delivery · up to 1 h</span>
            </span>
          </div>
          <div className="ah-panel">
            <b className="ah-h3">Plain panel</b>
            <p className="ah-body ahb-note">
              Calmer surface for forms, long text and staff screens: same outline, small shadow, no neon line.
            </p>
          </div>
        </div>
      </section>

      <section aria-labelledby="ds-tags">
        <h2 id="ds-tags" className="ah-h2">
          Tags, emblems and scoreboard
        </h2>
        <div className="ahb-row">
          <span className="ah-px is-hot">Hot</span>
          <span className="ah-px is-new">New</span>
          <span className="ah-px is-hot">Sale</span>
          <span className="ah-px is-p1">P1</span>
          <span className="ah-px is-p2">P2</span>
          <span className="ah-px is-lv">LV 2</span>
          <span className="ah-px">Soon</span>
          <span className="ah-wobble ahb-inline">
            <HotFlame size={44} />
          </span>
          <span className="ah-score">
            {money(24.5)}
            <small>total</small>
          </span>
        </div>
        <div className="ahb-row">
          <span className="ah-diamond">
            <Icon name="bolt" size={22} />
          </span>
          <span className="ah-diamond is-p2">
            <Icon name="bag" size={22} />
          </span>
          <span className="ah-diamond is-gold">
            <Icon name="shield" size={22} />
          </span>
          <span className="ah-diamond is-cyan">
            <Icon name="clock" size={22} />
          </span>
        </div>
        <div className="ah-sec-head">
          <span className="ah-diamond is-gold">
            <Icon name="flame" size={22} />
          </span>
          <h3 className="ah-h2">Popular right now</h3>
        </div>
        <p className="ah-body ahb-note">
          Section header: a diamond emblem, then the title. Scoreboards and counters only ever show real numbers from
          the database, or are left out.
        </p>
      </section>

      <section aria-labelledby="ds-controls">
        <h2 id="ds-controls" className="ah-h2">
          Tabs, chips and fields
        </h2>
        <div role="tablist" aria-label="Example world tabs" className="ah-tabs ahb-fit">
          {(
            [
              ["boost", "Boosting"],
              ["coach", "Coaching"],
              ["items", "Items"],
              ["accounts", "Accounts"],
            ] as const
          ).map(([k, l]) => (
            <button
              key={k}
              type="button"
              role="tab"
              aria-selected={aTab === k}
              className="ah-tab"
              onClick={() => setATab(k)}
            >
              {l}
            </button>
          ))}
        </div>
        <div role="tablist" aria-label="Example boosting tabs" className="ah-tabs is-p1 ahb-fit">
          {["Rank", "Wins", "Placement"].map((l, i) => (
            <button key={l} type="button" role="tab" aria-selected={i === 0} className="ah-tab">
              {l}
            </button>
          ))}
        </div>
        <div className="ahb-row">
          {["Selfplay", "Piloted", "Express"].map((c) => (
            <button key={c} type="button" className="ah-chip" aria-pressed={aChip === c} onClick={() => setAChip(c)}>
              {c}
            </button>
          ))}
        </div>
        <div className="ahb-fields">
          <label className="ah-field">
            Search games
            <input className="ah-input" type="search" placeholder="Type a game name" />
          </label>
          <label className="ah-field">
            Server
            <select className="ah-input" defaultValue="eu">
              <option value="eu">Europe</option>
              <option value="na">North America</option>
            </select>
          </label>
        </div>
      </section>

      <section aria-labelledby="ds-motion">
        <h2 id="ds-motion" className="ah-h2">
          Screen texture and motion
        </h2>
        <p className="ah-body ahb-note">
          Hero areas only get a faint CRT scanline and dot grid (under 3% opacity). Motion is cartoon timing: squash on
          press, wobble on sticker hover, a coin pop when something lands in the cart, and a short blinking hint. All of
          it stops when the visitor prefers reduced motion.
        </p>
        <div className="ahb-screen ah-screen">
          <span className="ah-blink" aria-hidden="true">
            Press start
          </span>
          <span className="ah-body">Pick a game to begin.</span>
        </div>
        <div className="ahb-row">
          <button type="button" className="ah-btn is-cta" onClick={() => setCoin((c) => c + 1)}>
            Add to cart
          </button>
          <span className="ahb-coin" aria-hidden="true">
            {coin > 0 && (
              <span key={coin} className="ah-coin is-pop">
                +1
              </span>
            )}
          </span>
          <span className="ah-wobble ahb-inline ah-px is-hot">Hover me</span>
        </div>
      </section>

      <section aria-labelledby="ds-words">
        <h2 id="ds-words" className="ah-h2">
          Words
        </h2>
        <ul className="ahb-rules ah-body">
          <li>Arcade words are welcome: “Select your mode”, “Player 1: Boosting”, “Player 2: Market”.</li>
          <li>The real action is always written plainly: “Pay now”, “Add to cart”, “Track order”.</li>
          <li>Payment comes before the service. Never write “pay after”.</li>
          <li>No invented numbers, fake reviews, fake “X people viewing”, fake countdowns or fake live activity.</li>
          <li>The house sells and prices everything. No “become a seller” or seller storefronts.</li>
        </ul>
      </section>

      <hr className="ahb-hr" />

      <section aria-labelledby="ds-today">
        <h2 id="ds-today" className="ah-h2">
          Components in use today
        </h2>
        <p className="ah-body ahb-note">
          What the live pages use now. They move to the Arcade House look page by page in the next stages.
        </p>
        <h3 className="ah-h3">Buttons</h3>
        <div className="ds-row">
          <Button variant="primary">Primary</Button>
          <Button variant="ghost">Ghost</Button>
          <Button variant="primary" size="sm">
            Small
          </Button>
          <Button variant="ghost" disabled>
            Disabled
          </Button>
          <Button variant="link">Link button</Button>
          <Button variant="danger" size="sm">
            Danger
          </Button>
        </div>
        <h3 className="ah-h3">Badges and chips</h3>
        <div className="ds-row">
          <AutoBadge text="Hot" />
          <AutoBadge text="New" />
          <AutoBadge text="Updated" />
          <Badge>Neutral</Badge>
          <AutoBadge text="Price drop" />
        </div>
        <div className="ds-row">
          {["All", "Selfplay", "Piloted"].map((c) => (
            <Chip key={c} on={chip === c} onClick={() => setChip(c)}>
              {c}
            </Chip>
          ))}
        </div>
        <h3 className="ah-h3">Tabs</h3>
        <TabBar
          label="Example tabs"
          items={
            [
              ["a", "Popular"],
              ["b", "Bundles"],
              ["c", "Raids"],
            ] as const
          }
          value={tab}
          onChange={setTab}
        />
        <h3 className="ah-h3">Cards</h3>
        <div className="ds-cards">
          <Card>
            <h4>Card</h4>
            <p className="muted">Glass panel with a soft shadow.</p>
          </Card>
          <article className="svc">
            <div className="s-art" aria-hidden="true">
              <span className="mono">Sa</span>
              <em className="bdg hot">
                <Icon name="flame" size={12} /> Popular
              </em>
            </div>
            <div className="s-body">
              <h4 className="name">Service card</h4>
              <p className="s-sum">Short description in one or two lines.</p>
              <ul className="inc">
                <li>What you get</li>
                <li>Another thing</li>
              </ul>
              <p className="eta">
                <Icon name="clock" size={14} /> Starts in 15 min <Badge tone="new">Quick start</Badge>
              </p>
            </div>
            <div className="s-buy">
              <div className="l-p">
                <b>{money(24.5)}</b>
              </div>
              <Stepper value={qty} onChange={setQty} />
            </div>
          </article>
          <Card>
            <h4>Price box</h4>
            <PriceBox was="$40" price={money(32)} />
            <p className="muted">Sale price with the old price struck through.</p>
          </Card>
        </div>
        <h3 className="ah-h3">Rating, avatar, tooltip</h3>
        <div className="ds-row">
          <RatingStars value={4} />
          <Avatar name="Mira" />
          <Avatar name="Omar" size={32} />
          <span>
            Selfplay or piloted?{" "}
            <Tooltip label="?" tip="Selfplay: you play with our group. Piloted: a booster plays your account." />
          </span>
        </div>
        <h3 className="ah-h3">Progress</h3>
        <Progress steps={["Pending", "In progress", "Completed", "Confirmed"]} current={1} />
        <h3 className="ah-h3">Accordion</h3>
        <Accordion
          items={[
            ["How fast do you start?", "Most orders start within an hour."],
            ["Is my account safe?", "Only your booster sees your login, and only while working."],
          ]}
        />
        <h3 className="ah-h3">Loading and empty</h3>
        <div className="ds-cards">
          <Skeleton count={2} />
        </div>
        <EmptyState
          title="Nothing here yet"
          text="Empty states explain what to do next."
          action={
            <Button variant="primary" size="sm">
              Do something
            </Button>
          }
        />
        <h3 className="ah-h3">Toast, modal and drawer</h3>
        <p className="muted">
          Toasts appear bottom-right (role status). Dialogs keep focus inside and Escape closes them. On phones the
          drawer opens as a bottom sheet.
        </p>
        <div className="ds-row">
          <Button size="sm" onClick={() => toast("Saved")}>
            Show toast
          </Button>
          <Button size="sm" onClick={() => toast("Something went wrong", true)}>
            Error toast
          </Button>
          <Button size="sm" onClick={() => setModal(true)}>
            Open dialog
          </Button>
          <Button size="sm" onClick={() => setDrawer(true)}>
            Open drawer
          </Button>
        </div>
        <Dialog open={modal} onOpenChange={setModal} title="Dialog" small>
          <p className="muted">Focus stays inside; Escape or the × closes it.</p>
        </Dialog>
        <Drawer open={drawer} onOpenChange={setDrawer} title="Drawer">
          <p className="muted">Bottom sheet on phones, side panel on wide screens.</p>
        </Drawer>
      </section>
    </div>
  );
}
