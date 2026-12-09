"use client";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";
import { env, backendEnabled } from "@/lib/env";

// Target A (static export): one browser client, session in localStorage under the old key "gh_session".
// The old site stored { access_token, refresh_token, expires_at, user } there, which supabase-js reads as a
// valid session, so people who were signed in stay signed in after the switch.
// Target B (Vercel): replace this file's createClient with createBrowserClient from @supabase/ssr.
let client: SupabaseClient<Database> | null = null;

export function supabase(): SupabaseClient<Database> {
  if (!backendEnabled) throw new Error("The store isn’t connected to its database yet.");
  client ??= createClient<Database>(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, {
    auth: { storageKey: "gh_session", persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
  });
  return client;
}
