import { call } from "../rpc";
import type { Json } from "@/types/database";

// Turnstile (08_turnstile.sql). The pass itself comes from the captcha Edge Function (lib/supabase/edge.ts).
export type TurnstileConfig = { site_key?: string; forms?: boolean; auth?: boolean };
export const turnstileConfig = () => call<"turnstile_config", TurnstileConfig | null>("turnstile_config");
export const turnstileStatus = <T = Json>() => call<"turnstile_status", T>("turnstile_status");
export const setTurnstile = (siteKey: string, secret: string, forms: boolean, auth: boolean) =>
  call("set_turnstile", { p_site_key: siteKey || "", p_secret: secret || "", p_forms: !!forms, p_auth: !!auth });
