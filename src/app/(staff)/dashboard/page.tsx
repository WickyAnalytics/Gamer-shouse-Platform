import type { Metadata } from "next";
import { DashboardPage } from "@/features/orders/dashboard/DashboardPage";

export const metadata: Metadata = {
  title: "Orders",
  robots: { index: false },
  alternates: { canonical: "dashboard/" },
};
export default function Page() {
  return <DashboardPage />;
}
