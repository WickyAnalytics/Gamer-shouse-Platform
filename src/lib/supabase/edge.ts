// Typed calls to the Edge Functions. Same requests as the old site (apikey header; the functions run with
// "Verify JWT" off and check everything themselves). supabase/functions/* is unchanged.
import { env } from "@/lib/env";
import { supabase } from "@/lib/supabase/client";

const fn = (name: string) => `${env.NEXT_PUBLIC_SUPABASE_URL.replace(/\/$/, "")}/functions/v1/${name}`;
const headers = (extra: Record<string, string> = {}) => ({
  apikey: env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
  "Content-Type": "application/json",
  ...extra,
});
const json = async (r: Response): Promise<Record<string, unknown>> =>
  (await r.json().catch(() => ({}))) as Record<string, unknown>;

/** Turnstile token → one-time pass the database accepts (supabase/functions/captcha). */
export async function captchaPass(token: string, action: string): Promise<string> {
  const r = await fetch(fn("captcha"), { method: "POST", headers: headers(), body: JSON.stringify({ token, action }) });
  const j = await json(r);
  if (!r.ok || !j.pass) throw new Error(String(j.error || "The anti-spam check failed. Please try again."));
  return String(j.pass);
}

/** Online payment page URL for a payment started with payment_start (supabase/functions/payments). */
export async function paymentCheckout(payment: string, ticket: string): Promise<string> {
  const r = await fetch(fn("payments"), {
    method: "POST",
    headers: headers(),
    body: JSON.stringify({ action: "checkout", payment, ticket }),
  });
  const j = await json(r);
  if (!r.ok || !j.url)
    throw new Error(
      String(
        j.error ||
          (r.status === 404
            ? "Online payment isn’t set up yet (the payments function is missing). Please pay on Discord."
            : "The payment could not start. Please try again."),
      ),
    );
  return String(j.url);
}

/** Asks PayPal to refund a pending refund request in full (an admin with the Payments permission; their own sign-in is sent). */
export async function paymentRefund(refund: string): Promise<{ status: "done" | "pending"; message?: string }> {
  const { data } = await supabase().auth.getSession();
  const token = data.session?.access_token;
  if (!token) throw new Error("Sign in again to send this refund");
  const r = await fetch(fn("payments"), {
    method: "POST",
    headers: headers({ Authorization: `Bearer ${token}` }),
    body: JSON.stringify({ action: "refund", refund }),
  });
  const j = await json(r);
  if (!r.ok)
    throw new Error(
      String(
        j.error || (r.status === 404 ? "The payments function is missing" : "The refund could not be sent. Try again"),
      ),
    );
  return {
    status: j.status === "pending" ? "pending" : "done",
    message: typeof j.message === "string" ? j.message : undefined,
  };
}

export type SupportEvent = {
  t: "delta" | "status" | "card" | "handoff" | "reset" | "done" | "error";
  [k: string]: unknown;
};
/** The AI agent's answer as a stream of small events (supabase/functions/support, server-sent events). */
export async function supportStream(
  thread: string,
  ticket: string,
  onEvent: (e: SupportEvent) => void,
  signal?: AbortSignal,
) {
  const r = await fetch(fn("support"), {
    method: "POST",
    signal,
    headers: headers(),
    body: JSON.stringify({ thread, ticket }),
  });
  if (!r.ok || !r.body) throw new Error(String((await json(r)).error || "The assistant is not available right now"));
  const rd = r.body.getReader();
  const dec = new TextDecoder();
  let buf = "";
  for (;;) {
    const { done, value } = await rd.read();
    if (done) break;
    buf += dec.decode(value, { stream: true });
    let i;
    while ((i = buf.indexOf("\n\n")) >= 0) {
      const line = buf.slice(0, i).trim();
      buf = buf.slice(i + 2);
      if (line.startsWith("data:")) {
        try {
          onEvent(JSON.parse(line.slice(5)) as SupportEvent);
        } catch {
          /* ignore a malformed event, like before */
        }
      }
    }
  }
}

/** Staff: an AI-suggested reply (needs the staff member's access token). */
export async function supportSuggest(thread: string, accessToken: string | null): Promise<string> {
  const r = await fetch(fn("support"), {
    method: "POST",
    headers: headers(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
    body: JSON.stringify({ action: "suggest", thread }),
  });
  const j = await json(r);
  if (!r.ok) throw new Error(String(j.error || "No suggestion right now"));
  return String(j.text || "");
}
