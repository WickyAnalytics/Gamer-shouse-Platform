import type { Metadata } from "next";
import { SpamPage } from "@/features/admin/tools/ToolPages";

export const metadata: Metadata = { title: "Spam protection", robots: { index: false } };
export default function Page() {
  return <SpamPage />;
}
