"use client";
import Link from "next/link";
import { useState } from "react";
import { Drawer } from "@/components/ui/Drawer";
import { Button } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { features } from "@/lib/features";
import { useUi } from "@/lib/ui-store";
import { canOpen, isPlatformAdmin } from "@/lib/access";
import { useSignOut } from "@/features/auth/use-sign-out";
import { AdminButton } from "@/features/admin/slots";
import type { Currency } from "@/features/pricing/lib/money";
import type { Ctx } from "@/features/auth/use-ctx";
import type { ShellData } from "@/features/catalog/shell";
import { GlobalSearch } from "./GlobalSearch";
import { GameTile, popularGames } from "./GameTile";

/** Who is signed in, in one word, for the panel header. The database decides what each person may really do. */
const roleName = (ctx: Ctx) =>
  isPlatformAdmin(ctx.me) ? "Admin" : ctx.staff ? "Staff" : ctx.booster ? "Booster" : ctx.signed ? "Client" : "Guest";

function L({
  href,
  icon,
  onPick,
  children,
}: {
  href: string;
  icon?: string;
  onPick: () => void;
  children: React.ReactNode;
}) {
  return (
    <Link href={href} onClick={onPick}>
      {icon ? (
        <span className="sm-ic" aria-hidden="true">
          {icon}
        </span>
      ) : null}
      {children}
    </Link>
  );
}

/** The menu icon's side panel (a bottom sheet on phones): a Menu tab and a Settings tab, each showing only what the
 *  signed-in role uses. Search sits on top on phones, where the header has no room for it. */
export function MobileSheetMenu({
  shell,
  ctx,
  cur,
  curs,
  onCur,
}: {
  shell: ShellData;
  ctx: Ctx;
  cur: Currency;
  curs: Currency[];
  onCur: (c: string) => void;
}) {
  const signOut = useSignOut();
  const may = (path: string) => canOpen(path, ctx.me);
  const works = [routes.dashboard(), routes.hub(), routes.jobs()].some(may);
  const runs = [routes.admin(), routes.support(), routes.roles()].some(may);
  const open = useUi((u) => u.sheetOpen);
  const setOpen = useUi((u) => u.setSheet);
  const openLogin = useUi((u) => u.openLogin);
  const close = () => setOpen(false);
  const [tab, setTab] = useState<"menu" | "settings">("menu");
  const discord = safeUrl(shell.site.discord);
  const signIn = (
    <Button
      variant="primary"
      onClick={() => {
        close();
        void openLogin("in");
      }}
    >
      Sign in or create account
    </Button>
  );
  const menu = (
    <nav className="sheet-links" aria-label="Menu">
      <h3 className="sm-h">Select your mode</h3>
      <div className="sm-modes">
        <Link className="sm-mode is-p1" href={routes.boosting()} onClick={close}>
          <span className="ah-px is-p1">P1</span>
          <b>Boosting</b>
          <small>Real players level and rank for you</small>
        </Link>
        {features.marketplace ? (
          <Link className="sm-mode is-p2" href={routes.marketplace()} onClick={close}>
            <span className="ah-px is-p2">P2</span>
            <b>Market</b>
            <small>Coins, items and accounts</small>
          </Link>
        ) : (
          <Link className="sm-mode is-p2 is-soon" href={routes.marketplace()} onClick={close}>
            <span className="ah-px is-p2">P2</span>
            <b>Market</b>
            <small>Coming soon</small>
          </Link>
        )}
      </div>
      <h3 className="sm-h">Shop</h3>
      <L onPick={close} href={routes.games()} icon="🎮">
        All games
      </L>
      <L onPick={close} href={routes.boosting("rewards")} icon="🎁">
        Rewards
      </L>
      <L onPick={close} href={routes.section("how")} icon="🧭">
        How it works
      </L>
      <L onPick={close} href={routes.section("faq")} icon="❓">
        FAQ
      </L>
      <h3 className="sm-h">My stuff</h3>
      {ctx.signed ? (
        <L onPick={close} href={routes.account()} icon="📦">
          My orders
        </L>
      ) : null}
      <L onPick={close} href={routes.track()} icon="🔎">
        Track order
      </L>
      {works ? (
        <>
          <h3 className="sm-h">Work</h3>
          {may(routes.dashboard()) ? (
            <L onPick={close} href={routes.dashboard()} icon="📋">
              Orders desk
            </L>
          ) : null}
          {may(routes.hub()) ? (
            <L onPick={close} href={routes.hub()} icon="👥">
              Team hub
            </L>
          ) : null}
          {may(routes.jobs()) ? (
            <>
              <L onPick={close} href={routes.jobs()} icon="🧰">
                Jobs
              </L>
              <L onPick={close} href={routes.myProfile()} icon="🪪">
                My public profile
              </L>
            </>
          ) : null}
        </>
      ) : null}
      {runs ? (
        <>
          <h3 className="sm-h">Run the shop</h3>
          {may(routes.admin()) ? (
            <L onPick={close} href={routes.admin()} icon="🛠️">
              Admin
            </L>
          ) : null}
          {may(routes.support()) ? (
            <L onPick={close} href={routes.support()} icon="💬">
              Support inbox
            </L>
          ) : null}
          {may(routes.roles()) ? (
            <L onPick={close} href={routes.roles()} icon="🔑">
              Members
            </L>
          ) : null}
        </>
      ) : null}
      {!ctx.signed ? signIn : null}
      {discord && (
        <a href={discord} target="_blank" rel="noopener">
          <span className="sm-ic" aria-hidden="true">
            <Icon name="chat" />
          </span>
          Join our Discord
        </a>
      )}
    </nav>
  );
  const settings = (
    <div className="sheet-links">
      {curs.length > 1 && (
        <label className="cur-sel wide">
          Show prices in{" "}
          <select value={cur.code} onChange={(e) => onCur(e.target.value)}>
            {curs.map((c) => (
              <option key={c.code} value={c.code}>
                {c.code}
              </option>
            ))}
          </select>
        </label>
      )}
      {ctx.signed ? (
        <>
          <h3 className="sm-h">My account</h3>
          <L onPick={close} href={routes.account()} icon="👤">
            Account and orders
          </L>
          <L onPick={close} href={routes.twoFactor()} icon="🔒">
            Two-step sign-in
          </L>
          {may(routes.myProfile()) ? (
            <L onPick={close} href={routes.myProfile()} icon="🎮">
              Booster profile and games
            </L>
          ) : null}
          {ctx.admin ? (
            <>
              <h3 className="sm-h">Site settings</h3>
              {/* close the panel first so the editor opens on its own */}
              <span className="sm-adms" onClickCapture={close}>
                <AdminButton action="edit-site" className="sm-adm">
                  🎨 Brand, colours, payments and Discord
                </AdminButton>
                <AdminButton action="home-sections" className="sm-adm">
                  🏠 Arrange homepage
                </AdminButton>
              </span>
            </>
          ) : null}
          <button
            type="button"
            className="sm-out"
            onClick={async () => {
              close();
              await signOut();
            }}
          >
            Sign out
          </button>
        </>
      ) : (
        <>
          <p className="muted">Sign in to see your account settings.</p>
          {signIn}
        </>
      )}
    </div>
  );
  return (
    <Drawer open={open} onOpenChange={setOpen} title="Menu" className="site-menu">
      {ctx.signed ? (
        <div className="sm-me">
          <i aria-hidden="true">{(ctx.initial || "U").slice(0, 1).toUpperCase()}</i>
          <span>
            <b>{ctx.initial.includes("@") ? ctx.initial.split("@")[0] : ctx.initial}</b>
            <small>{roleName(ctx)}</small>
          </span>
        </div>
      ) : null}
      <GlobalSearch shell={shell} admin={ctx.admin} cur={cur} inSheet onPick={close} />
      {/* two plain tabs (no tabs library: this panel is on every page) */}
      <div className="k-tabs ah-tabs sm-tabs" role="tablist" aria-label="Menu sections">
        {(["menu", "settings"] as const).map((k) => (
          <button
            key={k}
            type="button"
            role="tab"
            className="ah-tab"
            id={`sm-tab-${k}`}
            aria-controls={`sm-panel-${k}`}
            aria-selected={tab === k}
            data-state={tab === k ? "active" : "inactive"}
            tabIndex={tab === k ? 0 : -1}
            onClick={() => setTab(k)}
            onKeyDown={(e) => {
              if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
              const next = tab === "menu" ? "settings" : "menu";
              setTab(next);
              document.getElementById(`sm-tab-${next}`)?.focus();
            }}
          >
            {k === "menu" ? "Menu" : "Settings"}
          </button>
        ))}
      </div>
      <div role="tabpanel" id={`sm-panel-${tab}`} aria-labelledby={`sm-tab-${tab}`}>
        {tab === "menu" ? menu : settings}
      </div>
      <h3 className="mg-h">Popular games</h3>
      <div className="mg-pop sheet-pop">
        {popularGames(shell.games).map((g) => (
          <GameTile key={g.id} g={g} small onPick={close} />
        ))}
      </div>
    </Drawer>
  );
}
