"use client";
import Link from "next/link";
import { Fragment, useEffect, useRef, useState } from "react";
import { btn } from "@/components/ui/Button";
import { routes } from "@/lib/routes";
import { bump } from "@/lib/motion";
import { useUi } from "@/lib/ui-store";
import { money } from "@/features/pricing/lib/money";
import { parseOptions } from "@/features/pricing/lib/options";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { useStore, type Store } from "@/features/catalog/use-store";
import { cartItems, cartLines } from "@/features/cart/lib/cart";
import { useCart, usePicks } from "@/features/cart/store";
import { useRefreshRuns } from "@/features/runs/use-runs";
import type { Run } from "@/features/runs/lib/runs";
import { useAuth } from "@/features/auth/store";
import { canBuyNow, useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { useChatUi } from "./state";
import { useRouter } from "next/navigation";
import * as M from "./chat-model";
import type { Card, Msg } from "./chat-model";
import { HelpHome, HelpSearch, HelpTabs, type Go, type View } from "./HelpDesk";

const frames = () => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));

const when = (t?: string) => {
  try {
    return t ? new Date(t).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : "";
  } catch {
    return "";
  }
};
const when2 = (t: unknown) => {
  try {
    return new Date(String(t)).toLocaleString([], {
      weekday: "short",
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
    });
  } catch {
    return "";
  }
};
const str = (v: unknown) => (v == null ? "" : String(v));

// a picked option label → the index the site keeps for it (the database gets labels, the site keeps indexes)
function picksFromLabels(options: unknown, labels: unknown) {
  const gs = parseOptions(options as string[]),
    ls = Array.isArray(labels) ? labels : [];
  return gs.map((g, i) =>
    g.range
      ? typeof ls[i] === "string"
        ? ls[i]
        : undefined
      : g.addon
        ? (Array.isArray(ls[i]) ? (ls[i] as unknown[]) : [])
            .map((l) => g.choices.findIndex((c) => c.label === l))
            .filter((k) => k >= 0)
        : Math.max(
            0,
            g.choices.findIndex((c) => c.label === ls[i]),
          ),
  );
}

/** What the agent may know about where the visitor is (legacy app.chatHost.page). */
function pageCtx(store: Store | undefined) {
  const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
  let path = location.pathname;
  if (base && path.startsWith(base)) path = path.slice(base.length) || "/";
  const items = store?.catalog.items ?? [];
  const seg = path.split("/").filter(Boolean).map(decodeURIComponent);
  const svc = seg[0] === "service" ? rowsOf({ items }, "service").find((r) => r.id === seg[1]) : undefined;
  const game = seg[0] === "game" ? (seg[1] ?? "") : str(svc?.data.game);
  const order = seg[0] === "track" ? new URLSearchParams(location.search).get("code") || "" : "";
  const st = { items, runs: (store?.runs ?? []) as unknown as Run[] };
  const cart = useCart.getState().cart,
    picks = usePicks.getState().picks;
  return {
    game,
    page: (path + location.search).slice(0, 200),
    order,
    cart: rowsOf(st, "game")
      .flatMap((g) => (cart[g.data.slug] ? cartItems(cartLines(st, g, cart[g.data.slug]!, picks)) : []))
      .slice(0, 30),
  };
}

export function ChatPanel() {
  const store = useStore().data;
  const refreshRuns = useRefreshRuns();
  const open = useChatUi((s) => s.open);
  const focusHuman = useChatUi((s) => s.focusHuman);
  const draftReq = useChatUi((s) => s.draft);
  const attachReq = useChatUi((s) => s.attach);
  const s = M.useChat();
  const panel = useRef<HTMLElement>(null);
  const log = useRef<HTMLOListElement>(null);
  const near = useRef(true);
  const storeRef = useRef(store);
  // which screen shows: the help-center Home and Help, or the conversation (Messages)
  const [pick, setPick] = useState<View | null>(null);
  const view: View = pick ?? (s.thread ? "chat" : "home");

  // what the chat needs from the rest of the site (legacy chatHost)
  useEffect(() => {
    storeRef.current = store;
    M.setHost({
      page: () => pageCtx(storeRef.current),
      // the agent (or a team member's quote) puts a configured service or run seats in the cart
      addToCart: (raw, discount) => {
        const line = raw as { game?: string; run?: string; id?: string; qty?: number; opts?: unknown } | null;
        if (!line || !canBuyNow()) return false;
        const items = storeRef.current?.catalog.items ?? [];
        const g = rowsOf({ items }, "game").find((x) => x.data.slug === line.game);
        if (!g) return false;
        const cart = useCart.getState();
        if (line.run) {
          cart.setQty(g.data.slug, "run:" + line.run, Math.max(1, Math.min(100, +(line.qty ?? 1) || 1)));
          if (!(storeRef.current?.runs ?? []).some((x) => (x as { id: string }).id === line.run))
            void refreshRuns().catch(() => {});
        } else {
          const r = rowsOf({ items }, "service").find((x) => x.id === line.id);
          if (!r) return false;
          usePicks.getState().setPicks(r.id, picksFromLabels(r.data.options, line.opts));
          cart.setQty(g.data.slug, r.id, Math.max(1, Math.min(99, +(line.qty ?? 1) || 1)));
        }
        if (discount && !useUi.getState().disc)
          useUi.getState().setDisc({ code: String(discount).toUpperCase(), percent: 0 });
        bump(".hdr-cart");
        return true;
      },
      openCart: () => useUi.getState().setCart(true),
      signedIn: () => !!useAuth.getState().session,
      email: () => useAuth.getState().session?.user.email || "",
    });
  }, [store, refreshRuns]);

  // first load: poll a saved conversation (legacy init)
  useEffect(() => {
    if (M.useChat.getState().thread) void M.poll().then(M.schedule);
    return M.stopSchedule;
  }, []);

  // a problem report on an order opened a chat for this browser
  useEffect(() => {
    const a = useChatUi.getState().takeAttach();
    if (a) void M.attach(a.thread, a.token).then(() => setPick("chat"));
  }, [attachReq]);

  // open / close
  useEffect(() => {
    if (!open) {
      M.schedule();
      return;
    }
    let live = true;
    void (async () => {
      await M.loadCfg();
      if (M.useChat.getState().thread) await M.poll();
      if (!live) return;
      // "Ask for a price" and "Talk to a human" links go straight to the conversation
      if (focusHuman || useChatUi.getState().draft) {
        setPick("chat");
        await frames();
        if (!live) return;
      }
      const p = panel.current;
      const draft = useChatUi.getState().takeDraft();
      const box = p?.querySelector<HTMLTextAreaElement>("#cp-text");
      if (draft && box && !box.value.trim()) box.value = draft;
      (focusHuman
        ? p?.querySelector<HTMLElement>("[data-chat=human]")
        : (p?.querySelector<HTMLElement>("#cp-name") ?? p?.querySelector<HTMLElement>("#cp-text"))
      )?.focus();
      if (log.current) log.current.scrollTop = log.current.scrollHeight;
      M.schedule();
    })();
    return () => {
      live = false;
    };
  }, [open, focusHuman, draftReq]);

  // keep the newest message in view while the reader is at the bottom
  useEffect(() => {
    const l = log.current;
    if (l && (near.current || s.live)) l.scrollTop = l.scrollHeight;
  }, [s.msgs, s.live, s.rate, s.thanks, s.offerLeave]);
  useEffect(() => {
    const l = log.current;
    if (l) l.scrollTop = l.scrollHeight;
  }, [s.paintN]);
  // after sending, the cursor goes back to the message box
  const wasBusy = useRef(false);
  useEffect(() => {
    if (wasBusy.current && !s.busy && open) panel.current?.querySelector<HTMLElement>("#cp-text")?.focus();
    wasBusy.current = s.busy;
  }, [s.busy, open]);
  useEffect(() => {
    M.onRestoreText((t) => {
      const el = panel.current?.querySelector<HTMLTextAreaElement>("#cp-text");
      if (el && !el.value) el.value = t;
    });
  }, []);

  useEffect(() => {
    if (view === "chat" && log.current) log.current.scrollTop = log.current.scrollHeight;
  }, [view]);

  const close = () => {
    useChatUi.getState().setOpen(false);
    // the button is hidden while the panel is open; show it now so focus can go back to it
    document.body.classList.remove("chat-open");
    document.getElementById("chat-fab")?.focus();
  };
  const signed = !!useAuth((a) => a.session);
  const cfg = s.cfg ?? {};
  const pageOrder = open ? pageCtx(store).order : "";
  const av = String(cfg.avatar || "").trim();
  const showRate = s.rate;

  const go: Go = {
    close,
    toChat: (ask) => {
      setPick("chat");
      void frames().then(() => {
        const box = panel.current?.querySelector<HTMLTextAreaElement>("#cp-text");
        if (ask && box && !box.value.trim()) box.value = ask;
        (panel.current?.querySelector<HTMLElement>("#cp-name") ?? box)?.focus();
      });
    },
    toAgent: () => {
      setPick("chat");
      void frames().then(() => M.human(() => panel.current?.querySelector<HTMLElement>("#cp-name")?.focus()));
    },
  };

  const onCardAdd = (m: Msg, ci: number) => {
    const c = m.meta?.cards?.[ci] as (Card & { line?: unknown; discount?: unknown }) | undefined;
    if (c && M.getHost().addToCart(c.line, c.discount)) M.markCardAdded(m.id ?? m.lk!, m.id != null, ci);
  };

  return (
    <section
      ref={panel}
      id="chat-panel"
      className="chat-panel"
      role="dialog"
      aria-modal="false"
      aria-labelledby="cp-title"
      hidden={!open}
      onKeyDown={(e) => {
        if (e.key === "Escape") {
          e.preventDefault();
          close();
        }
      }}
    >
      {open ? (
        <>
          <div className="cp-head">
            <span className="cp-av">
              {/^https:\/\//.test(av) ? (
                // eslint-disable-next-line @next/next/no-img-element -- admin-set avatar URL, any host
                <img src={av} alt="" width={36} height={36} />
              ) : (
                <span aria-hidden="true">{av || (cfg.agent_name || "S").slice(0, 1)}</span>
              )}
            </span>
            <div className="cp-t">
              <h2 id="cp-title">{cfg.agent_name || "Support"}</h2>
              <small id="cp-sub" aria-live="polite">
                {M.subline(s)}
              </small>
            </div>
            {s.thread && s.status !== "resolved" ? (
              <button type="button" className={btn("ghost sm")} data-chat="end" onClick={() => M.endChat()}>
                End chat
              </button>
            ) : null}
            <button type="button" className="x" data-chat="close" aria-label="Close chat" onClick={close}>
              ×
            </button>
          </div>
          {view === "home" ? (
            <HelpHome signedIn={signed} go={go} toHelp={() => setPick("help")} />
          ) : view === "help" ? (
            <HelpSearch store={store} signedIn={signed} go={go} />
          ) : (
            <>
              <div className="cp-bar">
                <button
                  type="button"
                  className={btn("ghost sm") + " cp-human"}
                  data-chat="human"
                  disabled={s.status === "waiting" || s.status === "assigned"}
                  onClick={() => void M.human(() => panel.current?.querySelector<HTMLElement>("#cp-name")?.focus())}
                >
                  Talk to a human
                </button>
                {s.order || pageOrder ? (
                  <span className="muted">
                    About order <b>{s.order || pageOrder}</b>
                  </span>
                ) : null}
              </div>
              <ol
                ref={log}
                className="cp-log"
                id="cp-log"
                tabIndex={0}
                aria-live="polite"
                aria-label="Conversation"
                onScroll={(e) => {
                  const l = e.currentTarget;
                  near.current = l.scrollHeight - l.scrollTop - l.clientHeight < 80;
                }}
              >
                <li className="cp-msg bot">
                  <span className="cp-who">{cfg.agent_name || "Assistant"}</span>
                  <p dir="auto">{cfg.welcome || "Hi! How can we help?"}</p>
                </li>
                {s.msgs.map((m, idx) => (
                  <MsgItem key={m.id ?? `l${m.lk}`} m={m} idx={idx} s={s} onAdd={onCardAdd} close={close} />
                ))}
                {s.offerLeave && !s.left ? <LeaveForm email={M.getHost().email()} /> : null}
                {showRate ? <RateForm /> : null}
                {s.thanks ? (
                  <li className="cp-sys">
                    Thanks for your feedback!{" "}
                    <button
                      type="button"
                      className="linkish"
                      data-chat="new"
                      onClick={() => {
                        M.newChat();
                        requestAnimationFrame(() =>
                          panel.current?.querySelector<HTMLElement>("#cp-text, #cp-name")?.focus(),
                        );
                      }}
                    >
                      Start a new chat
                    </button>
                  </li>
                ) : null}
              </ol>
              <p className="cp-err err" id="cp-err" role="alert">
                {s.err}
              </p>
              <div id="cp-form" key={s.paintN}>
                {!s.thread && !signed ? (
                  <form
                    id="cp-start"
                    className="cp-start"
                    onSubmit={(e) => {
                      e.preventDefault();
                      const f = e.currentTarget;
                      void M.submitText(f, f.querySelector<HTMLTextAreaElement>("#cp-text")?.value || "", () => {});
                    }}
                  >
                    <p className="muted">Tell us who you are so we can reply if you leave.</p>
                    <div className="two">
                      <label>
                        Name
                        <input id="cp-name" name="name" required maxLength={80} autoComplete="name" />
                      </label>
                      <label>
                        E-mail
                        <input name="email" type="email" required maxLength={160} autoComplete="email" />
                      </label>
                    </div>
                    {pageOrder ? null : (
                      <label>
                        Order code (optional)
                        <input name="order" maxLength={40} placeholder="e.g. GH-3F9A27C1" autoComplete="off" />
                      </label>
                    )}
                    <label>
                      Message
                      <textarea
                        id="cp-text"
                        name="text"
                        rows={2}
                        maxLength={2000}
                        required
                        dir="auto"
                        placeholder="Ask about a service, a price or your order"
                      />
                    </label>
                    <button className={btn("primary")} type="submit">
                      Start chat
                    </button>
                  </form>
                ) : (
                  <form
                    id="cp-send"
                    className="cp-send"
                    onSubmit={(e) => {
                      e.preventDefault();
                      const f = e.currentTarget,
                        t = f.querySelector<HTMLTextAreaElement>("#cp-text");
                      void M.submitText(f, t?.value || "", () => {
                        if (t) t.value = "";
                      });
                    }}
                  >
                    <label className="sr-only" htmlFor="cp-text">
                      Your message
                    </label>
                    <textarea
                      id="cp-text"
                      name="text"
                      rows={1}
                      maxLength={2000}
                      dir="auto"
                      placeholder="Type a message…"
                      disabled={s.busy}
                      onKeyDown={(e) => {
                        // Enter sends, Shift+Enter makes a new line
                        if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
                          e.preventDefault();
                          e.currentTarget.form?.requestSubmit();
                        }
                      }}
                    />
                    <button className={btn("primary")} type="submit" disabled={s.busy} aria-label="Send">
                      Send
                    </button>
                  </form>
                )}
              </div>
            </>
          )}
          <HelpTabs view={view} set={setPick} unread={!!s.thread && s.status !== "resolved"} />
        </>
      ) : null}
    </section>
  );
}

function CardView({ c, onAdd, close }: { c: Card; onAdd: () => void; close: () => void }) {
  const buys = useCanBuy();
  const router = useRouter();
  const go = () => {
    if (matchMedia("(max-width: 700px)").matches) close();
  };
  if (c.type === "service")
    return (
      <div className="cp-card">
        <b>{str(c.title) || "Service"}</b>
        <small>{[str(c.game), c.eta ? `ETA ${str(c.eta)}` : ""].filter(Boolean).join(" · ")}</small>
        <span className="cp-price">
          {c.price == null ? (
            "Price on request"
          ) : (
            <>
              {c.from ? "From " : ""}
              <b>{money(Number(c.price))}</b>
              {c.unit ? (
                <>
                  {" "}
                  <small>{str(c.unit)}</small>
                </>
              ) : null}
            </>
          )}
        </span>
        <div className="cp-card-act">
          <Link className={btn("primary sm")} href={routes.service(str(c.id))} onClick={go}>
            See options &amp; order
          </Link>
        </div>
      </div>
    );
  if (c.type === "run") {
    const left = +str(c.seats_left) || 0;
    return (
      <div className="cp-card">
        <b>{str(c.title) || "Run"}</b>
        <small>
          {c.starts_at ? when2(c.starts_at) : "Flexible start"} · {left} seat{left === 1 ? "" : "s"} left
        </small>
        {c.price != null ? (
          <span className="cp-price">
            <b>{money(Number(c.price))}</b> a seat
          </span>
        ) : null}
        <div className="cp-card-act">
          <Link className={btn("ghost sm")} href={routes.game(str(c.game_slug))} onClick={go}>
            Book a seat
          </Link>
        </div>
      </div>
    );
  }
  if (c.type === "order")
    return (
      <div className="cp-card">
        <b>Order {str(c.code)}</b>
        <Link
          className={btn("ghost sm")}
          href={routes.track(str(c.code))}
          onClick={async (e) => {
            if (e.ctrlKey || e.metaKey || e.shiftKey) return void M.openOrderKey(str(c.code));
            e.preventDefault();
            await M.openOrderKey(str(c.code));
            go();
            router.push(routes.track(str(c.code)));
          }}
        >
          Track this order
        </Link>
      </div>
    );
  if (c.type !== "cart") return null;
  const qty = Number(c.qty) || 0;
  return (
    <div className="cp-card">
      <b>{str(c.title) || "Service"}</b>
      {c.options_text ? <small>{str(c.options_text)}</small> : null}
      {c.discount ? (
        <small>
          Discount code: <code>{str(c.discount)}</code>
        </small>
      ) : null}
      <span className="cp-price">
        {c.quote_only ? (
          "Price on request"
        ) : (
          <>
            {qty > 1 ? `${qty} × ${money(Number(c.unit_price))} = ` : ""}
            <b>{money(Number(c.total))}</b>
          </>
        )}
      </span>
      {buys ? (
      <div className="cp-card-act">
        {c.added ? (
          <span className="ok-t" role="status">
            ✓ In your cart
          </span>
        ) : (
          <button type="button" className={btn("ghost sm")} onClick={onAdd}>
            Add to cart
          </button>
        )}
        <button
          type="button"
          className={btn("primary sm")}
          data-chat="checkout"
          onClick={() => {
            M.getHost().openCart();
            if (matchMedia("(max-width: 700px)").matches) close();
          }}
        >
          Review &amp; checkout
        </button>
      </div>
      ) : (
        <CantBuy />
      )}
    </div>
  );
}

function MsgItem({
  m,
  idx,
  s,
  onAdd,
  close,
}: {
  m: Msg;
  idx: number;
  s: ReturnType<typeof M.useChat.getState>;
  onAdd: (m: Msg, ci: number) => void;
  close: () => void;
}) {
  if (m.role === "system")
    return (
      <li className="cp-sys" dir="auto">
        {m.body}
      </li>
    );
  const me = m.role === "client",
    who = me ? "You" : m.role === "admin" ? m.name || "Team" : s.cfg?.agent_name || "Assistant";
  const live = !!s.live && s.live.lk === m.lk && m.lk != null;
  const ch = m.meta?.choices || [];
  // number buttons from the menu bot: only on its latest message, while nobody from the team has the chat
  const lastBot = ch.length > 0 && s.status === "ai" && idx === s.msgs.length - 1;
  return (
    <li className={`cp-msg ${me ? "me" : m.role === "admin" ? "staff" : "bot"}`}>
      <span className="cp-who">
        {who}
        {m.role === "ai" ? (
          <>
            {" "}
            <i className="cp-tag">{m.meta?.bot ? "Bot" : "AI"}</i>
          </>
        ) : null}
        {m.at ? ` · ${when(m.at)}` : ""}
      </span>
      {m.body ? <p dir="auto">{m.body}</p> : null}
      {live && s.live!.status ? (
        <p className="cp-typing" aria-live="polite">
          <span className="dots" aria-hidden="true">
            <i />
            <i />
            <i />
          </span>{" "}
          {s.live!.status}
        </p>
      ) : null}
      {(m.meta?.cards || []).map((c, i) => (
        <CardView key={i} c={c} onAdd={() => onAdd(m, i)} close={close} />
      ))}
      {lastBot ? <Choices ch={ch} /> : null}
    </li>
  );
}

function Choices({ ch }: { ch: Array<{ n: string | number; label: string }> }) {
  const box = useRef<HTMLDivElement>(null);
  return (
    <div className="cp-choices" role="group" aria-label="Quick answers" ref={box}>
      {ch.map((x) => (
        <button
          key={String(x.n)}
          type="button"
          className="cp-choice"
          dir="auto"
          data-chat-choice={x.n}
          onClick={async () => {
            if (M.useChat.getState().busy) return;
            box.current?.querySelectorAll("button").forEach((b) => (b.disabled = true));
            await M.send(String(x.n));
            M.schedule();
            document.getElementById("cp-text")?.focus();
          }}
        >
          <b aria-hidden="true">{x.n}</b> {x.label}
        </button>
      ))}
    </div>
  );
}

function LeaveForm({ email }: { email: string }) {
  return (
    <li className="cp-leave">
      <form
        id="cp-leave"
        className="cp-box"
        onSubmit={(e) => {
          e.preventDefault();
          const x = Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>;
          void M.leave(x.via ?? "email", x.contact ?? "", x.body ?? "");
        }}
      >
        <p>
          <b>No one is free right now.</b> Leave a message and we will continue by e-mail or Discord.
        </p>
        <fieldset>
          <legend className="sr-only">Continue by</legend>
          <label className="ck">
            <input type="radio" name="via" value="email" defaultChecked /> E-mail
          </label>
          <label className="ck">
            <input type="radio" name="via" value="discord" /> Discord
          </label>
        </fieldset>
        <label>
          Your e-mail or Discord name
          <input name="contact" required maxLength={160} defaultValue={email} autoComplete="email" />
        </label>
        <label>
          Message (optional)
          <textarea name="body" rows={2} maxLength={2000} dir="auto" />
        </label>
        <button className={btn("primary sm")}>Leave message</button>
      </form>
    </li>
  );
}

function RateForm() {
  const ref = useRef<HTMLFormElement>(null);
  useEffect(() => {
    ref.current?.querySelector<HTMLInputElement>("input")?.focus();
  }, []);
  return (
    <li className="cp-rate">
      <form
        ref={ref}
        id="cp-rate"
        className="cp-box"
        onSubmit={(e) => {
          e.preventDefault();
          const x = Object.fromEntries(new FormData(e.currentTarget)) as Record<string, string>;
          void M.rate(x.rating ? +x.rating : null, x.note ?? "");
        }}
      >
        <p id="cp-rate-q">
          <b>Was this helpful?</b>
        </p>
        <div className="cp-stars" role="radiogroup" aria-labelledby="cp-rate-q">
          {[1, 2, 3, 4, 5].map((n) => (
            <Fragment key={n}>
              <label>
                <input type="radio" name="rating" value={n} />
                <span aria-hidden="true">★</span>
                <span className="sr-only">{n} of 5</span>
              </label>
            </Fragment>
          ))}
        </div>
        <label>
          Anything we can do better? (optional)
          <textarea name="note" rows={2} maxLength={500} dir="auto" />
        </label>
        <div className="row">
          <button className={btn("primary sm")}>Send</button>
          <button type="button" className={btn("ghost sm")} data-chat="skip-rate" onClick={() => void M.skipRate()}>
            Skip
          </button>
        </div>
      </form>
    </li>
  );
}
