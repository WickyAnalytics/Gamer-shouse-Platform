// The only public settings. They are compiled into the site and visible to everyone, by design: the database rules
// (RLS + RPC checks) decide what the anon key may do. Never add a secret here; scripts/check-build.mjs fails the build
// if a NEXT_PUBLIC_ name outside this list appears in the source.
// (Plain checks instead of a schema library: the library alone was about 80 KB of every page.)
const url = (name: string, v: string | undefined): string => {
  const s = (v ?? "").trim();
  if (!s) return "";
  try {
    new URL(s);
  } catch {
    throw new Error(`${name} must be a full address like https://example.com`);
  }
  return s;
};
const basePath = (v: string | undefined): string => {
  const s = (v ?? "").trim();
  if (!/^(\/[A-Za-z0-9._-]+)*\/?$/.test(s)) throw new Error("NEXT_PUBLIC_BASE_PATH must look like /Repo-Name");
  return s.replace(/\/$/, "");
};

// process.env.NEXT_PUBLIC_* must be written out in full so Next can inline them in the browser bundle.
export const env = {
  NEXT_PUBLIC_SUPABASE_URL: url("NEXT_PUBLIC_SUPABASE_URL", process.env.NEXT_PUBLIC_SUPABASE_URL),
  NEXT_PUBLIC_SUPABASE_ANON_KEY: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "",
  NEXT_PUBLIC_TURNSTILE_SITE_KEY: process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY ?? "",
  NEXT_PUBLIC_BASE_PATH: basePath(process.env.NEXT_PUBLIC_BASE_PATH),
  NEXT_PUBLIC_SITE_URL: url("NEXT_PUBLIC_SITE_URL", process.env.NEXT_PUBLIC_SITE_URL),
};

export const backendEnabled = !!(env.NEXT_PUBLIC_SUPABASE_URL && env.NEXT_PUBLIC_SUPABASE_ANON_KEY);
