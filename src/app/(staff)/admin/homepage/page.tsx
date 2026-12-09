import type { Metadata } from "next";
import { ArrangeHomePage } from "@/features/admin/tools/ToolPages";

export const metadata: Metadata = { title: "Arrange homepage", robots: { index: false } };
export default function Page() {
  return <ArrangeHomePage />;
}
