import type { Metadata } from "next";
import { AuthPage } from "@/features/auth/AuthPage";

export const metadata: Metadata = { title: "Two-factor sign-in", robots: { index: false } };

export default function Page() {
  return <AuthPage mode="2fa" />;
}
