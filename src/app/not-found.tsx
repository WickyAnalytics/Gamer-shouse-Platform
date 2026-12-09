import type { Metadata } from "next";
import { ClientRoute } from "@/features/catalog/ClientRoute";

export const metadata: Metadata = { title: "Page not found", robots: { index: false } };
export default function NotFound() {
  return <ClientRoute />;
}
