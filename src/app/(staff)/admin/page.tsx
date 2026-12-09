import type { Metadata } from "next";
import { AdminPage } from "@/features/hub/AdminPage";

export const metadata: Metadata = { title: "Admin", robots: { index: false }, alternates: { canonical: "admin/" } };
export default function Page() {
  return <AdminPage />;
}
