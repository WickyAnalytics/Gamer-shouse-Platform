"use client";
import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { hashToPath } from "@/lib/routes";

/**
 * Old links (#/game/…, #/track/CODE/paid, …) from shared messages, Discord and the PayPal / NOWPayments return
 * addresses land on the site root (or any page) with a hash. Send them to the new address, replacing history.
 */
export function HashRedirect() {
  const router = useRouter();
  useEffect(() => {
    const go = () => {
      const to = hashToPath(window.location.hash);
      if (to) router.replace(to);
    };
    go();
    window.addEventListener("hashchange", go);
    return () => window.removeEventListener("hashchange", go);
  }, [router]);
  return null;
}
