import type { Metadata } from "next";
import { JobsPage } from "@/features/jobs/JobsPage";

export const metadata: Metadata = {
  title: "Jobs",
  robots: { index: false },
  alternates: { canonical: "jobs/" },
};
export default function Page() {
  return <JobsPage />;
}
