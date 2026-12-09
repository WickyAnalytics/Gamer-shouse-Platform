import type { Metadata } from "next";
import { HubPage } from "@/features/hub/HubPage";

export const metadata: Metadata = { title: "Team hub", robots: { index: false }, alternates: { canonical: "hub/" } };
export default function Page() {
  return <HubPage />;
}
