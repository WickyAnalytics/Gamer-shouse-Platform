import type { Metadata } from "next";
import { Suspense } from "react";
import { RolesPage } from "@/features/roles/RolesPage";

export const metadata: Metadata = { title: "Members", robots: { index: false }, alternates: { canonical: "roles/" } };
export default function Page() {
  return (
    <Suspense>
      <RolesPage />
    </Suspense>
  );
}
