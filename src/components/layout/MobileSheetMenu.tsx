"use client";
import Link from "next/link";
import { Drawer } from "@/components/ui/Drawer";
import { Button } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { safeUrl } from "@/lib/url";
import { routes } from "@/lib/routes";
import { useUi } from "@/lib/ui-store";
import type { Currency } from "@/features/pricing/lib/money";
import type { Ctx } from "@/features/auth/use-ctx";
import type { ShellData } from "@/features/catalog/shell";
import { GlobalSearch } from "./GlobalSearch";
import { AccountLinks } from "./AccountLinks";
import { GameTile, popularGames } from "./GameTile";

/** Phone menu: a bottom sheet with search, links, currency and account (legacy shell.renderSheet). */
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
  const open = useUi((u) => u.sheetOpen);
  const setOpen = useUi((u) => u.setSheet);
  const openLogin = useUi((u) => u.openLogin);
  const close = () => setOpen(false);
  const discord = safeUrl(shell.site.discord);
  return (
    <Drawer open={open} onOpenChange={setOpen} title="Menu">
      <GlobalSearch shell={shell} admin={ctx.admin} cur={cur} inSheet onPick={close} />
      <nav className="sheet-links" aria-label="Menu">
        <Link href={routes.section("games")} onClick={close}>
          All games
        </Link>
        <Link href={routes.section("how")} onClick={close}>
          How it works
        </Link>
        <Link href={routes.section("rewards")} onClick={close}>
          Rewards
        </Link>
        <Link href={routes.section("faq")} onClick={close}>
          FAQ
        </Link>
        <Link href={routes.track()} onClick={close}>
          Track order
        </Link>
        {ctx.signed ? (
          <AccountLinks ctx={ctx} onPick={close} />
        ) : (
          <Button
            variant="primary"
            onClick={() => {
              close();
              void openLogin("in");
            }}
          >
            Sign in or create account
          </Button>
        )}
        {discord && (
          <a href={discord} target="_blank" rel="noopener">
            <Icon name="chat" /> Join our Discord
          </a>
        )}
      </nav>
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
      <h3 className="mg-h">Popular games</h3>
      <div className="mg-pop sheet-pop">
        {popularGames(shell.games).map((g) => (
          <GameTile key={g.id} g={g} small onPick={close} />
        ))}
      </div>
    </Drawer>
  );
}
