"use client";
// Cloudflare Turnstile in the browser. Nothing loads from Cloudflare until a protected form is sent and an admin has
// switched the check on (Admin → Spam protection). The database refuses the request without a valid pass anyway
// (verified server-side by the captcha Edge Function); this file only makes the honest path smooth.
import { turnstileConfig, type TurnstileConfig } from "@/lib/supabase/rpc/spam";
import { captchaPass } from "@/lib/supabase/edge";
import { env } from "@/lib/env";

type TS = {
  render: (el: HTMLElement, o: Record<string, unknown>) => string;
  remove: (id: string) => void;
};
declare global {
  interface Window {
    turnstile?: TS;
  }
}

let cfg: TurnstileConfig | null = null;
let cfgAt = 0;
let scriptP: Promise<TS> | null = null;

export async function config(): Promise<TurnstileConfig> {
  if (cfg && Date.now() - cfgAt < 5 * 60e3) return cfg;
  try {
    cfg = (await turnstileConfig()) || {};
  } catch {
    cfg = {}; // 08_turnstile.sql not run yet = off
  }
  if (!cfg.site_key && env.NEXT_PUBLIC_TURNSTILE_SITE_KEY)
    cfg = { ...cfg, site_key: env.NEXT_PUBLIC_TURNSTILE_SITE_KEY };
  cfgAt = Date.now();
  return cfg;
}

function loadScript(): Promise<TS> {
  return (scriptP ??= new Promise<TS>((res, rej) => {
    const s = document.createElement("script");
    s.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
    s.async = true;
    s.onload = () => (window.turnstile ? res(window.turnstile) : rej(new Error("The anti-spam check could not load.")));
    s.onerror = () => {
      scriptP = null;
      s.remove();
      rej(new Error("The anti-spam check could not load. Check your connection or ad blocker, then try again."));
    };
    document.head.appendChild(s);
  }));
}

/** Draws the check inside `host` (just above its send button) and resolves with a token. Most visitors never see it. */
async function token(host: HTMLElement, action: string, siteKey: string): Promise<string> {
  const ts = await loadScript();
  let box = host.querySelector<HTMLElement>(".ts-box");
  if (!box) {
    box = document.createElement("div");
    box.className = "ts-box";
    const btn = host.querySelector("[type=submit], [data-chat-send]");
    if (btn?.parentElement) btn.parentElement.before(box);
    else host.append(box);
  }
  const el = box;
  return new Promise((res, rej) => {
    let id: string | null = null;
    const done = <V>(fn: (v: V) => void, v: V) => {
      clearTimeout(timer);
      try {
        if (id !== null) ts.remove(id);
      } catch {
        /* already gone */
      }
      el.remove();
      fn(v);
    };
    const timer = setTimeout(() => done(rej, new Error("The anti-spam check timed out. Please try again.")), 120e3);
    id = ts.render(el, {
      sitekey: siteKey,
      action,
      appearance: "interaction-only",
      theme: "dark",
      "refresh-expired": "auto",
      callback: (t: string) => done(res, t),
      "error-callback": () => {
        done(rej, new Error("The anti-spam check failed. Please try again."));
        return true;
      },
    });
  });
}

/** Orders, custom requests and the first chat message: a one-time pass id, or null when the check is off. */
export async function formPass(host: HTMLElement, action: string): Promise<string | null> {
  const c = await config();
  if (!c.forms || !c.site_key) return null;
  return captchaPass(await token(host, action, c.site_key), action);
}

/** Sign-up and sign-in (Supabase Auth checks this token itself): a token, or null when the check is off. */
export async function authToken(host: HTMLElement): Promise<string | null> {
  const c = await config();
  if (!c.auth || !c.site_key) return null;
  return token(host, "auth", c.site_key);
}
