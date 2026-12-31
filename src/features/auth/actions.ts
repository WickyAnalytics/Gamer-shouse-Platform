"use client";
import { supabase } from "@/lib/supabase/client";
import { withBase } from "@/lib/url";
import { clearPrivate } from "./me";
import { useAuth } from "./store";

// Sign-in, sign-up, sign-out and two-factor (TOTP), with the old site's messages.
// captcha = Turnstile token when Supabase Auth's captcha protection is on, otherwise null.
export async function signIn(email: string, password: string, captcha: string | null = null) {
  const { data, error } = await supabase().auth.signInWithPassword({
    email,
    password,
    options: captcha ? { captchaToken: captcha } : undefined,
  });
  if (error) throw new Error(error.message || "Sign-in failed");
  useAuth.getState().setSession(data.session);
  await useAuth.getState().loadRole();
  return data.user;
}

export async function signUp(
  email: string,
  password: string,
  name: string,
  accountType = "client",
  discord = "",
  captcha: string | null = null,
) {
  const { data, error } = await supabase().auth.signUp({
    email,
    password,
    options: {
      // without this the confirmation link goes to the project's "Site URL", whatever that is set to
      // (Supabase must list this address under Authentication → URL Configuration → Redirect URLs)
      emailRedirectTo: `${window.location.origin}${withBase("/account/")}`,
      data: { name, account_type: accountType === "team" ? "team" : "client", discord },
      ...(captcha ? { captchaToken: captcha } : {}),
    },
  });
  if (error) {
    const m = error.message || "Sign-up failed";
    throw new Error(
      /signups? not allowed|signup.*disabled/i.test(m)
        ? "New accounts are switched off right now. Please try again later or contact us on Discord. (Admin: Supabase → Authentication → Sign In / Providers → turn on “Allow new users to sign up”.)"
        : /already registered|already exists/i.test(m)
          ? "This e-mail already has an account. Use Sign in instead."
          : m,
    );
  }
  // With e-mail confirmation on, Supabase answers a taken address with a fake success (no identities) and sends nothing.
  if (!data.session && data.user?.identities?.length === 0)
    throw new Error("This e-mail already has an account. Use Sign in, or “Forgot your password?”.");
  if (data.session) {
    useAuth.getState().setSession(data.session);
    await useAuth.getState().loadRole();
    return { signedIn: true };
  }
  return { signedIn: false }; // e-mail confirmation is on: the client must open the link first
}

export async function signOut() {
  try {
    await supabase().auth.signOut();
  } catch {
    /* signed out locally anyway, like before */
  }
  useAuth.getState().setSession(null);
  useAuth.getState().reset();
  clearPrivate();
}

// ── two-factor sign-in (Supabase Auth MFA, TOTP) ──
export async function currentAal(): Promise<string | null> {
  const { data } = await supabase().auth.mfa.getAuthenticatorAssuranceLevel();
  return data?.currentLevel ?? null;
}
export async function mfaFactors() {
  const { data, error } = await supabase().auth.mfa.listFactors();
  if (error) throw new Error(error.message);
  return data.totp;
}
export async function mfaEnroll() {
  const { data, error } = await supabase().auth.mfa.enroll({
    factorType: "totp",
    friendlyName: "Authenticator " + new Date().toISOString().slice(0, 10),
  });
  if (error) throw new Error(error.message);
  return data;
}
export async function mfaUnenroll(factorId: string) {
  const { error } = await supabase().auth.mfa.unenroll({ factorId });
  if (error) throw new Error(error.message);
}
/** Turns a correct 6-digit code into a stronger (aal2) session. Used for sign-in and to finish setting up. */
export async function mfaVerify(factorId: string, code: string) {
  const { data, error } = await supabase().auth.mfa.challengeAndVerify({
    factorId,
    code: String(code).replace(/\s/g, ""),
  });
  if (error) throw new Error(error.message);
  const { data: s } = await supabase().auth.getSession();
  useAuth.getState().setSession(s.session);
  await useAuth.getState().loadRole();
  return data;
}

// ── password reset (T-08): "Forgot password" → e-mail link → /reset/ → new password ──
// Supabase must list the /reset/ address under Authentication → URL Configuration → Redirect URLs (owner step).
/** Sends the reset e-mail. Always answers the same way, so nobody can use it to find out who has an account. */
export async function requestPasswordReset(email: string, captcha: string | null = null) {
  const { error } = await supabase().auth.resetPasswordForEmail(email, {
    redirectTo: `${window.location.origin}${withBase("/reset/")}`,
    ...(captcha ? { captchaToken: captcha } : {}),
  });
  // rate limits and a bad address are worth telling; "no such account" is not an error from Supabase
  if (error && /rate|too many|seconds|invalid/i.test(error.message)) throw new Error(error.message);
}

/** Sets a new password for the person the reset link signed in. */
export async function updatePassword(password: string) {
  const { error } = await supabase().auth.updateUser({ password });
  if (error)
    throw new Error(
      /same.*password|different from the old/i.test(error.message)
        ? "Choose a password you haven’t used before."
        : error.message || "Could not change the password",
    );
}
