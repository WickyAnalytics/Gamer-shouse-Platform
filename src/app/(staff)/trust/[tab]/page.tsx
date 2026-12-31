import type { Metadata } from "next";
import { TrustAdminPage } from "@/features/trust/admin/TrustAdminPage";

export const dynamicParams = false;
export function generateStaticParams() {
  return ["reviews", "disputes", "settings", "payments", "refunds", "payouts", "ledger", "pages"].map((tab) => ({ tab }));
}
export const metadata: Metadata = { title: "Reviews & problem reports", robots: { index: false } };
export default async function Page({ params }: { params: Promise<{ tab: string }> }) {
  const { tab } = await params;
  return <TrustAdminPage tab={tab} />;
}
