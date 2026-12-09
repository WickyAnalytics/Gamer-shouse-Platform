import type { Metadata } from "next";
import { AuthPage } from "@/features/auth/AuthPage";

export const metadata: Metadata = { title: "Create account", robots: { index: false } };

export default function Page() {
  return <AuthPage mode="up" />;
}
