import type { MetadataRoute } from "next";
import { env } from "@/lib/env";

export const dynamic = "force-static";
// Staff and account pages hold no public content; keep crawlers on the store.
export default function robots(): MetadataRoute.Robots {
  const site = (env.NEXT_PUBLIC_SITE_URL || "").replace(/\/?$/, "/");
  const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
  const no = ["dashboard/", "hub/", "admin/", "account/", "roles/", "support/", "trust/", "me/", "checkout/", "track/", "login/", "signup/", "two-factor/", "design/"];
  return {
    rules: { userAgent: "*", allow: `${base}/`, disallow: no.map((p) => `${base}/${p}`) },
    ...(site !== "/" ? { sitemap: `${site}sitemap.xml` } : {}),
  };
}
