"use client";
import { askForPrice } from "@/features/chat/widget/state";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { Modal, ModalClose, ModalTitle } from "@/components/ui/Dialog";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { Progress } from "@/components/ui/Progress";
import { toast } from "@/components/ui/Toast";
import { backendEnabled } from "@/lib/env";
import { color } from "@/lib/color";
import { cn } from "@/lib/cn";
import { routes } from "@/lib/routes";
import { safeUrl } from "@/lib/url";
import { useUi } from "@/lib/ui-store";
import { checkDiscount, claimOrder, createOrder } from "@/lib/supabase/rpc/orders";
import { money } from "@/features/pricing/lib/money";
import { useAuth } from "@/features/auth/store";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { signUp } from "@/features/auth/actions";
import { useStore } from "@/features/catalog/use-store";
import { rowsOf } from "@/features/catalog/lib/catalog";
import { cartItems, cartLines, cartSum, totalText, type CartLine } from "@/features/cart/lib/cart";
import { cartStep } from "@/features/cart/CartDrawer";
import { useCart, usePicks } from "@/features/cart/store";
import { PayChips, payMethods } from "@/features/payments/PayChips";
import { PayButtons } from "@/features/payments/PayButtons";
import { UsePoints } from "@/features/account/UsePoints";
import { VaultForm } from "@/features/orders/VaultForm";
import { rememberOrder } from "@/features/orders/saved";
import { PrivateLink } from "@/features/orders/PrivateLink";
import { useRefreshRuns } from "@/features/runs/use-runs";
import { seatsLeft, type Run } from "@/features/runs/lib/runs";
import { formPass } from "@/features/spam/turnstile";
import { rememberClaim } from "./claim";
import { orderText } from "./lib/order-text";
import { TeamCodeField, type TeamCodeHandle } from "./TeamCodeField";
import type { GameRow } from "@/features/catalog/types";

const STEPS = ["Details", "Payment", "Confirmation"];
function Steps({ cur }: { cur: number }) {
  return (
    <div className="co-steps">
      <Progress steps={STEPS} current={cur} />
    </div>
  );
}
type Done = { code: string; text: string; piloted: boolean; payable: boolean; email: string };

/** 3-step checkout for one game's cart (legacy render.renderOrder + app.openOrder): 1 Details → 2 Payment → 3 sent.
 *  Only step 2 sends. Prices here are a preview; create_order prices the order again in the database. */
export function CheckoutDialog() {
  const co = useUi((u) => u.checkout);
  const close = useUi((u) => u.closeCheckout);
  const store = useStore().data;
  const g = co && store ? rowsOf(store.catalog, "game").find((x) => x.data.slug === co.game) : undefined;
  const [done, setDone] = useState<Done | null>(null);
  const buys = useCanBuy();
  const open = !!co && !!g;
  return (
    <Modal
      open={open}
      onOpenChange={(o) => {
        if (!o) {
          close();
          setDone(null);
        }
      }}
      style={g ? ({ ["--acc" as string]: color(g.data.accent) } as React.CSSProperties) : undefined}
    >
      {open && g && store ? (
        done ? (
          <OrderDone done={done} site={store.catalog.site.data} payConfig={store.payConfig} />
        ) : !buys ? (
          <CantBuy className="p-6 pr-14" />
        ) : (
          <OrderForm key={g.id} g={g} startStep={co.step} onDone={setDone} />
        )
      ) : null}
    </Modal>
  );
}

function OrderForm({ g, startStep, onDone }: { g: GameRow; startStep: 1 | 2; onDone: (d: Done) => void }) {
  const store = useStore().data!;
  // the Terms and the Refund policy, once the owner has published them (Admin → Pages → Show)
  const legalLinks = ["terms", "refund"].flatMap((s) => rowsOf(store.catalog, "page").filter((r) => r.visible && r.data.slug === s));
  const close = useUi((u) => u.closeCheckout);
  const disc = useUi((u) => u.disc);
  const setDisc = useUi((u) => u.setDisc);
  const auth = useAuth();
  const cart = useCart((s) => s.cart[g.data.slug] ?? {});
  const picks = usePicks((s) => s.picks);
  const refreshRuns = useRefreshRuns();
  const [step, setStep] = useState<1 | 2>(startStep);
  const [msg, setMsg] = useState("");
  const [discMsg, setDiscMsg] = useState("");
  const [sending, setSending] = useState(false);
  const form = useRef<HTMLFormElement>(null);
  const tcode = useRef<TeamCodeHandle>(null);
  const st = { items: store.catalog.items, runs: store.runs as unknown as Run[] };
  const lines = cartLines(st, g, cart, picks);
  const site = store.catalog.site.data;
  const signed = !!auth.session;
  const sum = cartSum(lines),
    off = disc && sum.total ? Math.round(sum.total * disc.percent) / 100 : 0;
  // nothing left to order (last line removed): close, like the old dialog
  useEffect(() => {
    if (!lines.length) close();
  }, [lines.length, close]);
  if (!lines.length) return null;
  const goStep = (n: 1 | 2) => {
    const f = form.current!;
    if (n === 2) {
      const bad = [...f.querySelectorAll<HTMLInputElement>('[data-panel="1"] input, [data-panel="1"] textarea')].find((i) => !i.checkValidity());
      if (bad) {
        bad.reportValidity();
        return bad.focus();
      }
    }
    setStep(n);
    requestAnimationFrame(() => f.querySelector<HTMLElement>(n === 2 ? "[data-pay-first]" : "[name=name]")?.focus());
  };
  const applyDiscount = () => {
    const code = (form.current!.elements.namedItem("discount") as HTMLInputElement).value.trim();
    setDiscMsg("");
    if (!code) return setDisc(null);
    checkDiscount(code, sum.total).then(
      (pc) => setDisc({ code: code.toUpperCase(), percent: Number(pc) }),
      (err: Error) => {
        setDisc(null);
        setDiscMsg(err.message);
      },
    );
  };
  const submit = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget;
    const v = Object.fromEntries(new FormData(f)) as Record<string, string>;
    if (v.website) return;
    if (!f.checkValidity()) return f.reportValidity();
    setSending(true);
    setMsg("");
    try {
      if (!backendEnabled || store.catalog.source !== "db") throw new Error("Orders aren’t connected to the database yet. Please message us on Discord.");
      const tc = (await tcode.current?.forSubmit()) ?? { code: "", name: "" };
      const pass = await formPass(f, "order");
      const code = await createOrder(
        {
          game: g.data.slug,
          name: v.name ?? "",
          discord: v.discord,
          email: v.email,
          teamCode: tc.code,
          items: cartItems(lines),
          discount: disc?.code || (v.discount || "").trim() || undefined,
          notes: [v.character && "Server / character: " + v.character, v.message].filter(Boolean).join("\n"),
          plan: v.plan,
        },
        pass,
      );
      rememberOrder(code, g.data.name ?? "");
      useCart.getState().clearGame(g.data.slug);
      setDisc(null);
      onDone({
        code,
        text: orderText(g, lines, { name: v.name ?? "", discord: v.discord ?? "", character: v.character, discount: v.discount, plan: v.plan, message: v.message }, code, tc.name),
        piloted: lines.some((l) => /pilot/i.test(l.optText || "")),
        payable: lines.length > 0 && lines.every((l) => l.p !== null) && sum.total > 0,
        email: v.email ?? "",
      });
      if (lines.some((l) => l.run)) void refreshRuns();
    } catch (err) {
      setMsg((err as Error).message);
      setSending(false);
    }
  };
  const quoteLines = lines.filter((l) => l.p === null && !l.run);
  const lineRow = (l: CartLine) => (
    <li key={l.r.id} data-sid={l.r.id}>
      <span className="l-t">
        {l.r.data.title}
        {l.optText ? <small>{l.optText}</small> : null}
      </span>
      <span className="l-d" />
      <b className="l-p">{l.p !== null ? money(+(l.p * l.qty).toFixed(2)) : "Quote"}</b>
      <span className="qty">
        <button type="button" data-cart="dec" aria-label={`Remove one ${l.r.data.title}`} onClick={() => cartStep(g.data.slug, l, "dec")}>
          −
        </button>
        <span>{l.qty}</span>
        <button type="button" data-cart="inc" aria-label={`Add one ${l.r.data.title}`} disabled={!!l.run && l.qty >= seatsLeft(l.run)} onClick={() => cartStep(g.data.slug, l, "inc")}>
          +
        </button>
      </span>
    </li>
  );
  const chips = <PayChips cfg={store.payConfig} typed={site.payment_methods ?? []} />;
  return (
    <form id="order-form" ref={form} className="dlg-form order" noValidate data-step={step} onSubmit={(e) => void submit(e)}>
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>Checkout · {g.data.name}</h3>
        </ModalTitle>
        <ModalClose />
      </div>
      <Steps cur={step - 1} />
      <div className="ed-body">
        <fieldset className="co-step" data-panel="1" hidden={step !== 1}>
          <legend className="sr-only">Step 1 of 3: your details</legend>
          <ul className="ledger o-list">{lines.map(lineRow)}</ul>
          <p className="o-total">
            <span>Estimated total</span>
            <b>{totalText(sum)}</b>
          </p>
          {g.data.notice ? <p className="notice">{g.data.notice}</p> : null}
          <div className="two">
            <label>
              Your name
              <input name="name" required maxLength={120} autoComplete="name" defaultValue={auth.profile?.display_name ?? ""} autoFocus={startStep === 1} />
            </label>
            <label>
              Discord username
              <input name="discord" required maxLength={120} placeholder="e.g. yourname" autoComplete="off" defaultValue={auth.profile?.discord ?? ""} />
            </label>
          </div>
          <label>
            E-mail {signed ? null : <small>(for updates, and to create your account after the order)</small>}
            <input name="email" type="email" maxLength={160} autoComplete="email" placeholder={signed ? undefined : "you@example.com"} defaultValue={auth.session?.user.email ?? ""} />
          </label>
          <label>
            Server and character
            <input name="character" maxLength={200} placeholder="Server, character name, class, current level / GS" />
          </label>
          <TeamCodeField ref={tcode} />
          <label>
            Notes (optional)
            <textarea name="message" rows={3} maxLength={2500} placeholder="Anything we should know. Never write passwords here." />
          </label>
        </fieldset>
        <fieldset className="co-step" data-panel="2" hidden={step !== 2}>
          <legend className="sr-only">Step 2 of 3: payment</legend>
          {/* Pay-first (decided 2026-12-10): there is no "pay after" choice any more. The database makes every new order pay-first too. */}
          <input type="hidden" name="plan" value="upfront" />
          <p className="notice" tabIndex={-1} data-pay-first autoFocus={startStep === 2}>
            <b>Payment comes first.</b> You pay right after sending the order, and the work starts as soon as your payment is confirmed.
          </p>
          {payMethods(store.payConfig).length || (site.payment_methods ?? []).length ? (
            <div className="co-pay">
              <span className="muted">We accept</span>
              {chips}
            </div>
          ) : null}
          <p className="muted">{site.payment_note || "Pay online on the next screen, or by hand on Discord. Nothing is charged until you choose how to pay."}</p>
          {legalLinks.length ? (
            <p className="muted" data-agree>
              By paying you agree to the{" "}
              {legalLinks.map((p, i) => (
                <span key={p.data.slug}>
                  {i ? " and the " : ""}
                  <Link href={routes.page(p.data.slug)} target="_blank" rel="noopener">
                    {p.data.title}
                  </Link>
                </span>
              ))}
              .
            </p>
          ) : null}
          <div className="disc">
            <label>
              Discount code
              <span className="disc-row">
                <input name="discount" defaultValue={disc?.code ?? ""} maxLength={30} autoComplete="off" placeholder="Have a code?" />
                <button type="button" className={btn("ghost sm")} data-act="apply-discount" onClick={applyDiscount}>
                  Apply
                </button>
              </span>
            </label>
            {disc ? (
              <p className="ok">
                Code {disc.code} applied: {disc.percent}% off
              </p>
            ) : null}
            <p className="err" id="disc-msg" role="status">
              {discMsg}
            </p>
          </div>
          {off ? (
            <>
              <p className="o-sub">
                <span>Subtotal</span>
                <b>{money(+sum.total.toFixed(2))}</b>
              </p>
              <p className="o-sub">
                <span>Discount ({disc!.percent}%)</span>
                <b>−{money(+off.toFixed(2))}</b>
              </p>
            </>
          ) : null}
          <p className="o-total">
            <span>{off ? "Total" : "Estimated total"}</span>
            <b>{off ? money(+(sum.total - off).toFixed(2)) + (sum.quotes ? ` + ${sum.quotes} to quote` : "") : totalText(sum)}</b>
          </p>
          <input className="hp" name="website" tabIndex={-1} autoComplete="off" aria-hidden="true" />
        </fieldset>
      </div>
      {quoteLines.length ? (
        // no fixed price: no $0 orders (21_no_zero_orders.sql), staff quote it in the chat
        <p className="notice" data-quote-lines>
          {quoteLines.map((l) => l.r.data.title).join(", ")} {quoteLines.length > 1 ? "have no fixed price yet, so they can’t be ordered here. Remove them" : "has no fixed price yet, so it can’t be ordered here. Remove it"}{" "}
          from the cart, or{" "}
          <button type="button" className={btn("ghost sm")} data-act="ask-price" onClick={() => askForPrice(quoteLines.map((l) => l.r.data.title).join(", "), g.data.name)}>
            Ask for a price
          </button>
        </p>
      ) : null}
      <p className="err" id="order-msg" role="status">
        {msg}
      </p>
      <div className="row">
        {step === 1 ? (
          <>
            {/* distinct keys: React must not turn the clicked "Continue" button into the submit button in place, or
                the same click would send the order */}
            <button key="keep" type="button" className={btn("ghost")} data-cancel onClick={close}>
              Keep browsing
            </button>
            <button key="next" type="button" className={btn("primary")} data-step-go="2" disabled={quoteLines.length > 0} onClick={() => goStep(2)}>
              Continue to payment
            </button>
          </>
        ) : (
          <>
            <button key="back" type="button" className={btn("ghost")} data-step-go="1" onClick={() => goStep(1)}>
              Back
            </button>
            <button key="send" className={btn("primary")} type="submit" disabled={sending || quoteLines.length > 0}>
              {sending ? "Sending…" : "Send order"}
            </button>
          </>
        )}
      </div>
    </form>
  );
}

function OrderDone({ done, site, payConfig }: { done: Done; site: { discord?: string | null }; payConfig: Parameters<typeof PayButtons>[0]["cfg"] }) {
  const close = useUi((u) => u.closeCheckout);
  const signed = !!useAuth((a) => a.session);
  const discord = safeUrl(site.discord);
  const [acct, setAcct] = useState<null | "made" | "mail">(null);
  const [payTotal, setPayTotal] = useState<number | null>(null);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const text = useRef<HTMLTextAreaElement>(null);
  const codeEl = useRef<HTMLParagraphElement>(null);
  useEffect(() => codeEl.current?.focus(), []);
  const copy = () => {
    const t = text.current!;
    t.select();
    (navigator.clipboard?.writeText(t.value) ?? Promise.reject()).then(
      () => toast("Copied"),
      () => {
        document.execCommand("copy");
        toast("Copied");
      },
    );
  };
  const makeAccount = async (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = e.currentTarget,
      v = (n: string) => (f.elements.namedItem(n) as HTMLInputElement).value;
    setErr("");
    setBusy(true);
    try {
      const r = await signUp(v("email").trim(), v("password"), "", "client");
      if (r.signedIn) {
        await claimOrder(done.code).catch(() => {});
        setAcct("made");
      } else {
        rememberClaim(done.code);
        setAcct("mail");
      }
    } catch (er) {
      setErr((er as Error).message);
      setBusy(false);
    }
  };
  return (
    <div className="dlg-form order done">
      <div className="ed-head">
        <ModalTitle asChild>
          <h3>Order sent</h3>
        </ModalTitle>
        <ModalClose />
      </div>
      <Steps cur={2} />
      <div className="ed-body">
        <p className="big-code" tabIndex={-1} ref={codeEl}>
          {done.code}
        </p>
        {done.payable && payMethods(payConfig).length ? (
          <section className="co-paynow" aria-labelledby="co-pay-h">
            <h3 id="co-pay-h">Pay now</h3>
            <p className="muted">Work starts once your payment is confirmed. Pay securely online now, or later from the order page.</p>
            <UsePoints code={done.code} onTotal={setPayTotal} />
            <PayButtons cfg={payConfig} code={done.code} amount={payTotal} />
          </section>
        ) : null}
        <p>
          Save this order number. <b>Next step:</b> join our Discord and send us the message below, so we can confirm the price, ETA and payment.
        </p>
        {signed ? null : <PrivateLink code={done.code} />}
        <textarea id="order-text" ref={text} rows={7} readOnly aria-label="Order message" value={done.text} />
        <div className="row l">
          <button type="button" className={btn("ghost")} data-copy onClick={copy}>
            <Icon name="copy" size={16} /> Copy message
          </button>
          {discord ? (
            <a className={btn("primary")} href={discord} target="_blank" rel="noopener">
              <Icon name="chat" size={16} /> Open Discord
            </a>
          ) : null}
          <Link className={btn("ghost")} href={routes.track(done.code)} onClick={() => setTimeout(close)}>
            <Icon name="search" size={16} /> Track this order
          </Link>
        </div>
        {done.piloted ? <VaultForm code={done.code} st={null} /> : null}
        {signed && !acct ? null : (
          <section className="co-acct" aria-labelledby="co-acct-h">
            {acct === "made" ? (
              <p className="ok">
                <Icon name="check" size={16} /> Account created. This order is in{" "}
                <Link href={routes.account()} onClick={close}>
                  My orders
                </Link>
                .
              </p>
            ) : acct === "mail" ? (
              <p className="ok">
                <Icon name="mail" size={16} /> Almost done: open the link we just e-mailed you, then sign in. We add this order to your account automatically.
              </p>
            ) : (
              <>
                <h3 id="co-acct-h">Create your account</h3>
                <p className="muted">Follow this order, chat with your booster and collect rewards. We add this order to your account.</p>
                <form id="acct-new" data-code={done.code} onSubmit={(e) => void makeAccount(e)}>
                  <div className="two">
                    <label>
                      E-mail
                      <input name="email" type="email" required maxLength={160} autoComplete="email" defaultValue={done.email} />
                    </label>
                    <label>
                      Password
                      <input name="password" type="password" required minLength={8} maxLength={72} autoComplete="new-password" />
                    </label>
                  </div>
                  <p className="err" role="status">
                    {err}
                  </p>
                  <button className={btn("primary sm")} type="submit" disabled={busy}>
                    Create account
                  </button>
                </form>
              </>
            )}
          </section>
        )}
      </div>
      <div className="row">
        <button type="button" className={cn(btn("ghost"))} data-cancel onClick={close}>
          Close
        </button>
      </div>
    </div>
  );
}
