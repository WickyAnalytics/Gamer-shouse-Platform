"use client";
import { useEffect } from "react";
import { backendEnabled } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";
import { setRpcClient } from "@/lib/supabase/rpc";
import { claimPending } from "@/features/checkout/claim";
import { useCart, usePicks } from "@/features/cart/store";
import { useCurrencyCode } from "@/features/cart/currency";
import { useAuth } from "./store";

/** Restores the session (old "gh_session" key), loads the site team and my role, and keeps them in sync. */
export function AuthBootstrap() {
  useEffect(() => {
    void useCart.persist.rehydrate();
    void usePicks.persist.rehydrate();
    useCurrencyCode.getState().hydrate();
    if (!backendEnabled) {
      useAuth.setState({ ready: true });
      return;
    }
    const db = supabase();
    setRpcClient(() => db);
    let alive = true;
    (async () => {
      const { data } = await db.auth.getSession();
      const st = useAuth.getState();
      st.setSession(data.session);
      try {
        await st.loadTeam();
        if (data.session) {
          await st.loadRole();
          void claimPending();
        }
      } catch (e) {
        console.warn("Backend unavailable", e);
      }
      if (alive) useAuth.setState({ ready: true });
    })();
    const { data: sub } = db.auth.onAuthStateChange((event, session) => {
      const st = useAuth.getState();
      if (event === "SIGNED_OUT") {
        st.setSession(null);
        st.reset();
      } else if (event === "TOKEN_REFRESHED" || event === "USER_UPDATED") st.setSession(session);
    });
    return () => {
      alive = false;
      sub.subscription.unsubscribe();
    };
  }, []);
  return null;
}
