"use client";
import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { routes } from "@/lib/routes";

/** Old links to the Orders desk and the Team hub: a booster's work is in /jobs/ now (47). */
export function ToJobs() {
  const router = useRouter();
  useEffect(() => router.replace(routes.jobs()), [router]);
  return <div className="wrap empty page-nf" aria-busy="true" />;
}
