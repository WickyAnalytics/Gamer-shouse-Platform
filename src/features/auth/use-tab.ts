"use client";
import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { isTab, tabsOf } from "@/lib/access";
import { routes } from "@/lib/routes";
import { useMe, useMeState } from "./use-me";

const HREF = { "/support/": routes.support, "/roles/": routes.roles, "/trust/": routes.trust };

/**
 * The open section of a tabbed staff page. A section the person may not open stays closed (RoleGate says who it is for).
 * An unknown one becomes the first section they may open, and the address is corrected.
 */
export function useTab(page: keyof typeof HREF, want: string | null | undefined, fix = true) {
  const router = useRouter();
  const ready = useMeState() === "ready";
  const tabs = tabsOf(page, useMe());
  const known = !!want && isTab(page, want);
  const tab = known ? want : tabs[0];
  const to = fix && ready && !known && tab && (want || page === "/trust/") ? HREF[page](tab) : null;
  useEffect(() => {
    if (to) router.replace(to);
  }, [to, router]);
  return { tab, tabs };
}
