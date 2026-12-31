"use client";
import { readJson, writeJson } from "@/lib/storage";
import { claimOrder } from "@/lib/supabase/rpc/orders";

// A guest who created an account after ordering: add those orders to the account once they are signed in (gh_claim).
export const pendingClaims = () => readJson<string[]>("gh_claim", []);
export const rememberClaim = (code: string) => writeJson("gh_claim", [...new Set([...pendingClaims(), code])]);
export async function claimPending() {
  const codes = pendingClaims();
  if (!codes.length) return;
  const left: string[] = [];
  for (const c of codes) {
    try {
      await claimOrder(c);
    } catch (e) {
      if (!/already|not found|another|private link|account that placed/i.test((e as Error).message)) left.push(c);
    }
  }
  writeJson("gh_claim", left.length ? left : null);
}
