// Supabase Edge Function "captcha". Deploy with JWT verification OFF (guests call it before they have an account):
//   supabase functions deploy captcha --no-verify-jwt
// Optional: supabase secrets set TURNSTILE_SECRET=...  (otherwise the key saved in Admin → Spam protection is used)
import { makeHandler } from "./core.js";

Deno.serve(makeHandler({
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  TURNSTILE_SECRET: Deno.env.get("TURNSTILE_SECRET") || "",
}));
