import type { Metadata } from "next";
import { DesignPage } from "@/features/design/DesignPage";

export const metadata: Metadata = { title: "Design system", robots: { index: false } };

export default function Page() {
  return <DesignPage />;
}
