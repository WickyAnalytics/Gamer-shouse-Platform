import type { Metadata } from "next";
import { TwoFactorPage } from "@/features/auth/TwoFactorPage";

export const metadata: Metadata = { title: "Two-step sign-in", robots: { index: false } };

export default function Page() {
  return <TwoFactorPage />;
}
