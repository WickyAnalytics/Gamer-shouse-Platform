import type { Metadata } from "next";
import { VerifyPage } from "@/features/identity/VerifyPage";

export const metadata: Metadata = { title: "Verify your identity", robots: { index: false }, alternates: { canonical: "me/verify/" } };
export default function Page() {
  return <VerifyPage />;
}
