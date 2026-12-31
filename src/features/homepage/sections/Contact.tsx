"use client";
import { useCanBuy } from "@/features/auth/use-me";
import { CantBuy } from "@/features/auth/CantBuy";
import { btn } from "@/components/ui/Button";
import Link from "next/link";
import { useRef, useState } from "react";
import { Icon } from "@/components/ui/Icon";
import { Media } from "@/components/ui/Media";
import { backendEnabled } from "@/lib/env";
import { routes } from "@/lib/routes";
import { createOrder } from "@/lib/supabase/rpc/orders";
import { formPass } from "@/features/spam/turnstile";
import { rememberOrder } from "@/features/orders/saved";
import { PrivateLink } from "@/features/orders/PrivateLink";
import { useAuth } from "@/features/auth/store";
import { GameArt } from "@/features/catalog/components/GameArt";
import { TeamCodeField, type TeamCodeHandle } from "@/features/checkout/TeamCodeField";
import type { GameRow, SiteData, Source } from "@/features/catalog/types";

/** "Talk to us" and the custom request form (legacy homeContact + the #req-form handler). The request is an order
 *  without items; create_order checks the anti-spam pass and the team code again in the database. */
export function Contact({ s, games, discord, source }: { s: SiteData; games: GameRow[]; discord: string; source: Source }) {
  const tcode = useRef<TeamCodeHandle>(null);
  const [msg, setMsg] = useState<{ t: string; ok?: boolean }>({ t: "" });
  const [busy, setBusy] = useState(false);
  const [sent, setSent] = useState("");
  const signed = useAuth((s) => !!s.session);
  const buys = useCanBuy();
  const art = games.find((g) => g.visible) ?? games[0];
  const initials = String(s.brand || "GH")
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0])
    .join("")
    .toUpperCase()
    .padEnd(2, "H");

  async function submit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget,
      f = new FormData(form),
      v = (k: string) => String(f.get(k) ?? "");
    const say = (t: string, ok = false) => setMsg({ t, ok });
    if (v("website")) return say("Thanks!", true);
    if (!form.checkValidity()) return void form.reportValidity();
    if (!v("discord") && !v("email")) return say("Add a Discord username or an email so we can reply.");
    if (!backendEnabled || source !== "db") return say("Requests aren’t connected yet. Please contact us on Discord.");
    setBusy(true);
    try {
      const tc = (await tcode.current?.forSubmit()) ?? { code: "", name: "" };
      const pass = await formPass(form, "order");
      const code = await createOrder({ game: v("game") || null, name: v("name"), discord: v("discord"), email: v("email"), teamCode: tc.code, items: [], notes: v("message"), plan: "after" }, pass);
      rememberOrder(code, "Custom request");
      setSent(code);
      form.reset();
      tcode.current?.reset();
      say(`Request sent. Your reference is ${code}. We’ll reply on Discord or by email.`, true);
    } catch (err) {
      say((err as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section id="contact" className="alt contact">
      <div className="wrap contact-grid">
        <div className="talk-left">
          <div className="tl-art" aria-hidden="true">
            {s.talk_media ? <Media url={s.talk_media} className="tl-media" /> : <GameArt d={art?.data ?? {}} className="wide" />}
          </div>
          <div className="tl-body">
            <h2>Talk to us</h2>
            <p className="lead">Discord is the fastest way to reach us. Join the server to confirm an order, ask for a quote, or request a game we don’t list yet.</p>
            <div className="tl-cta">
              {discord ? (
                <a className={btn("primary big")} href={discord} target="_blank" rel="noopener">
                  <Icon name="chat" size={20} /> Join our Discord
                </a>
              ) : null}
              <Link className={btn("ghost big")} href={routes.track()}>
                <Icon name="search" size={18} /> Track your order
              </Link>
            </div>
            {s.email ? (
              <p className="reach">
                <Icon name="mail" /> <a href={`mailto:${s.email}`}>{s.email}</a>
              </p>
            ) : null}
          </div>
          <div className="tl-card glass" aria-label="Example of an order tracker">
            <div className="tlc-top">
              <b>
                <Icon name="clock" size={16} /> Order tracker
              </b>
              <span>Example</span>
            </div>
            <p className="tlc-code">{initials}-7K2QX9AB</p>
            <ol className="tlc-steps">
              <li>Pending</li>
              <li>In progress</li>
              <li>Completed</li>
              <li>Paid</li>
            </ol>
            <i className="tlc-bar" />
            <p className="muted">You always see where your order is, and you confirm when the job is done.</p>
          </div>
        </div>
        {buys ? (<form id="req-form" className="card form" noValidate onSubmit={submit}>
          <h3>Custom request</h3>
          <p className="muted">Need something that isn’t on a price list? Tell us and we’ll quote it.</p>
          <div className="two">
            <label>
              Your name
              <input name="name" required maxLength={120} autoComplete="name" />
            </label>
            <label>
              Discord username
              <input name="discord" maxLength={120} placeholder="so we can message you" />
            </label>
          </div>
          <div className="two">
            <label>
              Game
              <select name="game">
                {games
                  .filter((g) => g.visible)
                  .map((g) => (
                    <option key={g.id} value={g.data.slug}>
                      {g.data.name}
                    </option>
                  ))}
                <option value="">Another game</option>
              </select>
            </label>
            <label>
              Email (optional)
              <input type="email" name="email" maxLength={160} autoComplete="email" />
            </label>
          </div>
          <TeamCodeField ref={tcode} />
          <label>
            What do you need?
            <textarea name="message" rows={4} required minLength={5} maxLength={3000} placeholder="Server, character, what you want done and by when" />
          </label>
          <input className="hp" name="website" tabIndex={-1} autoComplete="off" aria-hidden="true" />
          <p className={msg.ok ? "err ok" : "err"} id="req-msg" role="status">
            {msg.t}
          </p>
          {sent && !signed ? <PrivateLink code={sent} /> : null}
          <button className={btn("primary")} type="submit" disabled={busy}>
            {busy ? "Sending…" : "Send request"}
          </button>
        </form>
        ) : (
          <div className="card form">
            <h3>Custom request</h3>
            <CantBuy />
          </div>
        )}
      </div>
    </section>
  );
}
