import type { Metadata } from "next";
import { CatalogImportPage } from "@/features/admin/tools/ToolPages";

export const metadata: Metadata = { title: "Import catalog", robots: { index: false } };
export default function Page() {
  return <CatalogImportPage />;
}
