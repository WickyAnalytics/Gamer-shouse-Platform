"use client";
import { useEffect } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { backendEnabled } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";
import { setRpcClient } from "@/lib/supabase/rpc";
import { claimPending } from "@/features/checkout/claim";
import { useCart, usePicks } from "@/features/cart/store";
import { useCurrencyCode } from "@/features/cart/currency";
import { pollEvery } from "@/lib/poll";
import { clearPrivate, loadMe, meKey, setMeClient } from "./me";
import { useAuth } from "./store";

/** How often a signed-in page re-reads "who am I", so a role changed by an admin shows up without a reload. */
const ME_REFRESH_MS = 60_000;

/** Restores the session (old "gh_session" key), loads the site team and my role, and keeps them in sync. */
export function AuthBootstrap() {
  const qc = useQueryClient();
  useEffect(() => {
    setMeClient(qc);
    return () => setMeClient(null);
  }, [qc]);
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
        useAuth.setState({ meFailed: true });
      }
      if (alive) useAuth.setState({ ready: true });
    })();
    // Every auth event that can change who this is, or what they may do (A1). The handler must not await Supabase calls
    // itself (supabase-js holds a lock while it runs), so the reload runs after it returns.
    const { data: sub } = db.auth.onAuthStateChange((event, session) => {
      const st = useAuth.getState();
      if (event === "SIGNED_OUT") {
        st.setSession(null);
        st.reset();
        clearPrivate();
      } else if (event === "SIGNED_IN") {
        // also fired for the same person when a tab regains focus: reload only when the person is new to this tab
        const changed = st.session?.user.id !== session?.user.id;
        if (changed && st.session) clearPrivate(); // somebody else signed in from another tab
        st.setSession(session);
        if (changed && st.team) setTimeout(() => void st.loadRole().catch(() => undefined), 0);
      } else if (event === "TOKEN_REFRESHED") {
        st.setSession(session);
      } else if (event === "USER_UPDATED" || event === "MFA_CHALLENGE_VERIFIED") {
        st.setSession(session);
        if (st.team) setTimeout(() => void st.loadRole().catch(() => undefined), 0);
      }
    });
    return () => {
      alive = false;
      sub.subscription.unsubscribe();
    };
  }, [qc]);
  return <MeSync />;
}

/** Keeps the store in step with the database while the page is open (A1, A3): refetches on focus and every minute. */
function MeSync() {
  const uid = useAuth((s) => s.session?.user.id);
  const email = useAuth((s) => s.session?.user.email ?? "");
  const teamId = useAuth((s) => s.team?.id);
  const ready = useAuth((s) => s.ready);
  const q = useQuery({
    queryKey: meKey(uid),
    queryFn: () => loadMe(uid!, email, teamId!),
    enabled: backendEnabled && ready && !!uid && !!teamId,
    staleTime: 20_000,
    refetchOnWindowFocus: true,
    refetchInterval: pollEvery(ME_REFRESH_MS),
    retry: 1,
  });
  useEffect(() => {
    // only an answer for the person who is signed in now
    if (q.data && uid && useAuth.getState().session?.user.id === uid) useAuth.getState().applyMe(q.data);
  }, [q.data, uid]);
  return null;
}
