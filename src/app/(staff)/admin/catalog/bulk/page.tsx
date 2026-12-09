import type { Metadata } from "next";
import { Suspense } from "react";
import { BulkEditPage } from "@/features/admin/tools/ToolPages";

export const metadata: Metadata = { title: "Bulk edit", robots: { index: false } };
export default function Page() {
  return (
    <Suspense>
      <BulkEditPage />
    </Suspense>
  );
}
