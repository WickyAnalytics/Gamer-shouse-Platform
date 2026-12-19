// Supabase Edge Function "payments". Deploy with JWT verification OFF (PayPal, NOWPayments and guests call it).
// Secrets: PAYPAL_CLIENT_ID, PAYPAL_SECRET, PAYPAL_WEBHOOK_ID, NOWPAYMENTS_API_KEY, NOWPAYMENTS_IPN_SECRET
import { makeHandler } from "./core.js";

Deno.serve(makeHandler({
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  SUPABASE_ANON_KEY: Deno.env.get("SUPABASE_ANON_KEY") || "",
  PAYPAL_CLIENT_ID: Deno.env.get("PAYPAL_CLIENT_ID") || "",
  PAYPAL_SECRET: Deno.env.get("PAYPAL_SECRET") || "",
  PAYPAL_WEBHOOK_ID: Deno.env.get("PAYPAL_WEBHOOK_ID") || "",
  NOWPAYMENTS_API_KEY: Deno.env.get("NOWPAYMENTS_API_KEY") || "",
  NOWPAYMENTS_IPN_SECRET: Deno.env.get("NOWPAYMENTS_IPN_SECRET") || "",
}));
