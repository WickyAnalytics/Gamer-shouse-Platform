// Supabase Edge Function "support": the AI support chat (see core.js). Deploy with JWT verification OFF
// (guests use the chat too; every request is checked by the database with a one-time ticket or the user's login):
//   supabase functions deploy support --no-verify-jwt
// Secret: ANTHROPIC_API_KEY (Supabase → Edge Functions → Secrets). SUPABASE_URL, SUPABASE_ANON_KEY and
// SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
// No CLI? Paste supabase/functions/support/paste-in-dashboard.ts into the dashboard editor instead (same code, one file).
import Anthropic from "npm:@anthropic-ai/sdk@1.18.0";
import { makeHandler } from "./core.js";

const env = {
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_ANON_KEY: Deno.env.get("SUPABASE_ANON_KEY")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  ANTHROPIC_API_KEY: Deno.env.get("ANTHROPIC_API_KEY") || "",
};
const anthropic = env.ANTHROPIC_API_KEY ? new Anthropic({ apiKey: env.ANTHROPIC_API_KEY }) : null;
Deno.serve(makeHandler(env, { anthropic, Anthropic }));
