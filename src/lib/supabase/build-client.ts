import "server-only";
import { createClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";
import { env, backendEnabled } from "@/lib/env";

// Build-time reads for pre-rendering public pages (generateStaticParams, page data, sitemap).
// Anon key only, never a session and never the service-role key: it can read exactly what any visitor can read.
export const buildClient = () =>
  backendEnabled
    ? createClient<Database>(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY, {
        auth: { persistSession: false, autoRefreshToken: false },
      })
    : null;
