"use client";
import Link from "next/link";
import { useEffect, useRef } from "react";
import { create } from "zustand";
import { Button } from "@/components/ui/Button";
import { toast } from "@/components/ui/Toast";
import { readJson, writeRaw } from "@/lib/storage";
import { routes } from "@/lib/routes";
import { useShell } from "@/features/catalog/use-shell";

// The choice is kept in this browser only (gh_cookies = {choice, at}). The site sets no advertising or tracking
// cookies today, so "Essential only" changes nothing yet; any future analytics must check cookieChoice() first.
const KEY = "gh_cookies";
export const cookieChoice = () => readJson<{ choice?: string } | null>(KEY, null)?.choice || "";

const useBar = create<{ open: boolean; focus: boolean; set: (open: boolean, focus?: boolean) => void }>((set) => ({
  open: false,
  focus: false,
  set: (open, focus = false) => set({ open, focus }),
}));
export function openCookieSettings() {
  try {
    localStorage.removeItem(KEY);
  } catch {}
  useBar.getState().set(true, true);
}

export function CookieBanner() {
  const { site, cookiesPage } = useShell();
  const { open, focus, set } = useBar();
  const first = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (!cookieChoice()) set(true);
  }, [set]);
  useEffect(() => {
    if (open && focus) first.current?.focus();
  }, [open, focus]);
  if (!open) return null; // closed on the server and until the browser has checked gh_cookies
  const choose = (choice: "all" | "essential") => {
    writeRaw(KEY, JSON.stringify({ choice, at: new Date().toISOString() }));
    set(false);
    toast("Cookie choice saved");
  };
  return (
    <div id="cookie-bar" className="cookie-bar" role="region" aria-label="Cookies">
      <p>
        {site.cookie_text ||
          "We use essential browser storage to keep you signed in, remember your cart and keep your chat open. We don’t use advertising cookies."}
        {cookiesPage && (
          <>
            {" "}
            <Link href={routes.page("cookies")}>Read our cookie policy</Link>
          </>
        )}
      </p>
      <div className="row">
        <Button ref={first} variant="ghost" size="sm" onClick={() => choose("essential")}>
          Essential only
        </Button>
        <Button variant="primary" size="sm" onClick={() => choose("all")}>
          Accept
        </Button>
      </div>
    </div>
  );
}
