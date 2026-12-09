"use client";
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
import { Countdown } from "@/components/ui/Countdown";
import { TabBar } from "@/components/ui/Tabs";
import { Dialog } from "@/components/ui/Dialog";
import { Drawer } from "@/components/ui/Drawer";
import { toast } from "@/components/ui/Toast";
import { money } from "@/features/pricing";

const SWATCHES: Array<[string, string]> = [
  ["Brand", "--site"],
  ["Second accent (HOT, sale)", "--accent2"],
  ["Background", "--bg"],
  ["Panel", "--panel"],
  ["Line", "--line"],
  ["Text", "--text"],
  ["Muted text", "--mute"],
  ["Success", "--ok"],
  ["Gold (stars)", "--gold"],
  ["Danger", "--danger"],
];

/** Design system page (/design): tokens and every shared component, as they look on the live site. */
export function DesignPage() {
  const [tab, setTab] = useState<"a" | "b" | "c">("a");
  const [chip, setChip] = useState("All");
  const [qty, setQty] = useState(2);
  const [modal, setModal] = useState(false);
  const [drawer, setDrawer] = useState(false);
  const [soon] = useState(() => new Date(Date.now() + 2 * 864e5 + 5 * 36e5).toISOString());
  return (
    <div className="wrap ds">
      <header className="ds-h">
        <h1>Design system</h1>
        <p className="lead">
          The building blocks of the store. Colours come from <b>Site settings</b> (brand colour and second colour), so
          changing them there changes every page.
        </p>
      </header>
      <section>
        <h2>Colour</h2>
        <ul className="ds-sws">
          {SWATCHES.map(([name, v]) => (
            <li key={v}>
              <span className="ds-sw" style={{ background: `var(${v})` }} />
              <b>{name}</b>
              <code>{v}</code>
            </li>
          ))}
        </ul>
      </section>
      <section>
        <h2>Type</h2>
        <p className="ds-type font-display text-4xl/none font-bold">Display · Rajdhani</p>
        <p className="font-display text-2xl font-bold">Heading 2xl</p>
        <p className="text-lg">Body large · DM Sans</p>
        <p>Body · DM Sans, 16px</p>
        <p className="text-sm text-mute">Small muted text</p>
      </section>
      <section>
        <h2>Space, radius, depth</h2>
        <div className="ds-row">
          {["--s1", "--s2", "--s3", "--s4", "--s6", "--s8", "--s12"].map((v) => (
            <span key={v} className="ds-space" style={{ width: `var(${v})` }} title={v} />
          ))}
        </div>
        <div className="ds-row">
          {["--r-sm", "--r", "--r-lg", "--r-pill"].map((v) => (
            <span key={v} className="ds-rad" style={{ borderRadius: `var(${v})` }}>
              {v}
            </span>
          ))}
          <span className="ds-rad shadow-glow">--glow</span>
        </div>
      </section>
      <section>
        <h2>Buttons</h2>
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
      </section>
      <section>
        <h2>Badges and chips</h2>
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
      </section>
      <section>
        <h2>Tabs</h2>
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
      </section>
      <section>
        <h2>Cards</h2>
        <div className="ds-cards">
          <Card>
            <h3>Card</h3>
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
              <h3 className="name">Service card</h3>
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
            <h3>Price box</h3>
            <PriceBox was="$40" price={money(32)} />
            <p className="muted">Sale price with the old price struck through.</p>
          </Card>
        </div>
      </section>
      <section>
        <h2>Rating, avatar, tooltip</h2>
        <div className="ds-row">
          <RatingStars value={4} />
          <Avatar name="Mira" />
          <Avatar name="Omar" size={32} />
          <span>
            Selfplay or piloted?{" "}
            <Tooltip label="?" tip="Selfplay: you play with our group. Piloted: a booster plays your account." />
          </span>
        </div>
      </section>
      <section>
        <h2>Countdown and progress</h2>
        <div className="ds-row">
          <Countdown until={soon} label="Sale ends in" />
        </div>
        <Progress steps={["Pending", "In progress", "Completed", "Confirmed"]} current={1} />
      </section>
      <section>
        <h2>Accordion</h2>
        <Accordion
          items={[
            ["How fast do you start?", "Most orders start within an hour."],
            ["Is my account safe?", "Only your booster sees your login, and only while working."],
          ]}
        />
      </section>
      <section>
        <h2>Loading and empty</h2>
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
      </section>
      <section>
        <h2>Toast, modal and drawer</h2>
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
