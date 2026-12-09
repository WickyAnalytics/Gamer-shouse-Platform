"use client";
import { useEffect } from "react";
import { color, onColor } from "@/lib/color";
import { mediaUrl } from "@/lib/url";
import { useShell } from "@/features/catalog/use-shell";
import { useCtx } from "@/features/auth/use-ctx";

/** Brand colours and the tab icon come from Site settings (legacy app.paint + setFavicon). */
export function SiteTheme() {
  const s = useShell().site;
  const { admin } = useCtx();
  useEffect(() => {
    const st = document.documentElement.style;
    const a = color(s.accent);
    const a2 = color(s.accent2, "#ff4fa3");
    st.setProperty("--site", a);
    st.setProperty("--on-site-auto", onColor(a));
    st.setProperty("--accent2", a2);
    st.setProperty("--on-accent2", onColor(a2));
  }, [s.accent, s.accent2]);
  useEffect(() => {
    const u = mediaUrl(s.favicon);
    if (!u) return;
    let l = document.querySelector<HTMLLinkElement>('link[rel="icon"]');
    if (!l) {
      l = document.createElement("link");
      l.rel = "icon";
      document.head.appendChild(l);
    }
    l.removeAttribute("type");
    if (l.href !== u) l.href = u;
  }, [s.favicon]);
  useEffect(() => {
    document.body.classList.toggle("is-admin", admin);
  }, [admin]);
  return null;
}
