import { defineConfig, devices } from "@playwright/test";

// Browser tests run against the static export in out/ served under the GitHub Pages folder, with every Supabase
// call answered by the local SQL database through tests/e2e/support/mock-supabase.ts (no real project needed).
const base = process.env.NEXT_PUBLIC_BASE_PATH || "/Gamer-shouse-Platform";
export default defineConfig({
  testDir: "tests",
  testMatch: ["e2e/**/*.spec.ts", "a11y/**/*.spec.ts"],
  globalSetup: "./tests/e2e/support/global-setup.ts",
  fullyParallel: false,
  workers: 1,
  reporter: [["list"]],
  use: {
    baseURL: `http://127.0.0.1:4173${base}/`,
    trace: "retain-on-failure",
    // Machines without the Playwright download can point at an installed Chromium.
    ...(process.env.PW_CHROMIUM_PATH ? { launchOptions: { executablePath: process.env.PW_CHROMIUM_PATH } } : {}),
  },
  webServer: { command: `node tests/e2e/support/serve.mjs ${base}`, port: 4173, reuseExistingServer: true },
  projects: [
    { name: "desktop", use: { ...devices["Desktop Chrome"], viewport: { width: 1440, height: 900 } } },
    { name: "mobile", use: { ...devices["Pixel 7"] } },
  ],
});
