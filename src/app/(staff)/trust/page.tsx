import type { Metadata } from "next";
import { TrustAdminPage } from "@/features/trust/admin/TrustAdminPage";

export const metadata: Metadata = { title: "Reviews & problem reports", robots: { index: false }, alternates: { canonical: "trust/reviews/" } };
export default function Page() {
  return <TrustAdminPage tab="reviews" />;
}
