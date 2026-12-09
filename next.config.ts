import type { NextConfig } from "next";

// Target A: GitHub Pages static export. Switching to Vercel (target B) = drop `output`, `images.unoptimized`
// and use the @supabase/ssr client helper in src/lib/supabase/client.ts (see docs/ARCHITECTURE.md).
const basePath = (process.env.NEXT_PUBLIC_BASE_PATH ?? "").replace(/\/$/, "");

const nextConfig: NextConfig = {
  output: "export",
  basePath: basePath || undefined,
  trailingSlash: true,
  images: { unoptimized: true },
  reactStrictMode: true,
  poweredByHeader: false,
  turbopack: {
    rules: {
      "*.css": { loaders: ["@tailwindcss/turbopack"], as: "*.css" },
    },
  },
};

export default async function config(): Promise<NextConfig> {
  if (process.env.ANALYZE === "true") {
    const { default: analyzer } = await import("@next/bundle-analyzer");
    return analyzer({ enabled: true, openAnalyzer: false })(nextConfig);
  }
  return nextConfig;
}
