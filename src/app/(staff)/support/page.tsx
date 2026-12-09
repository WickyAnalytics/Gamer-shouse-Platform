import type { Metadata } from "next";
import { Suspense } from "react";
import { SupportPage } from "@/features/support/SupportPage";

export const metadata: Metadata = { title: "Support", robots: { index: false }, alternates: { canonical: "support/" } };
export default function Page() {
  return (
    <Suspense>
      <SupportPage />
    </Suspense>
  );
}
