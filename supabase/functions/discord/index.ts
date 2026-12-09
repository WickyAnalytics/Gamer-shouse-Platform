// Supabase Edge Function "discord". Deploy with JWT verification OFF (Discord and the database call it):
//   supabase functions deploy discord --no-verify-jwt
import { makeHandler } from "./core.js";

const env = {
  SUPABASE_URL: Deno.env.get("SUPABASE_URL")!,
  SUPABASE_SERVICE_ROLE_KEY: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  DISCORD_BOT_TOKEN: Deno.env.get("DISCORD_BOT_TOKEN")!,
  DISCORD_PUBLIC_KEY: Deno.env.get("DISCORD_PUBLIC_KEY")!,
  SYNC_SECRET: Deno.env.get("SYNC_SECRET")!,
};
Deno.serve(makeHandler(env));
