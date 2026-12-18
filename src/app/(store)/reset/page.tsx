import type { Metadata } from "next";
import { ResetPage } from "@/features/auth/ResetPage";

export const metadata: Metadata = { title: "Reset your password", robots: { index: false } };

export default function Page() {
  return <ResetPage />;
}
