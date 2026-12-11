import type { Metadata, Viewport } from "next";
import { DM_Sans, Fredoka, Lilita_One, Silkscreen } from "next/font/google";
import "@/styles/globals.css";
import { env } from "@/lib/env";
import { withBase } from "@/lib/url";
import { Toaster } from "@/components/ui/Toast";
import { Providers } from "@/components/system/Providers";
import { HashRedirect } from "@/components/system/HashRedirect";
import { SiteTheme } from "@/components/system/SiteTheme";
import { Header } from "@/components/layout/Header";
import { Footer } from "@/components/layout/Footer";
import { SideTabs } from "@/components/layout/SideTabs";
import { JellyMark, MorphMark } from "@/components/brand/HouseMark";
import { CookieBanner } from "@/components/layout/CookieBanner";
import { AdminBottomBar } from "@/components/layout/AdminBottomBar";
import { LoginDialog } from "@/features/auth/LoginDialog";
import { ApplyDialog } from "@/features/account/ApplyDialog";
import { CartDrawer } from "@/features/cart/CartDrawer";
import { CheckoutDialog } from "@/features/checkout/CheckoutDialog";
import { ChatFab } from "@/features/chat/widget/ChatFab";
import { AdminLoader } from "@/features/admin/AdminLoader";
import { getBuildStore } from "@/features/catalog/server";
import { shellOf } from "@/features/catalog/shell";
import { ShellProvider } from "@/features/catalog/use-shell";

const display = Fredoka({
  subsets: ["latin"],
  weight: ["500", "600", "700"],
  variable: "--font-fredoka",
  display: "swap",
});
const title = Lilita_One({
  subsets: ["latin"],
  weight: "400",
  variable: "--font-lilita",
  display: "swap",
});
const body = DM_Sans({
  subsets: ["latin"],
  weight: ["400", "500", "700"],
  variable: "--font-dm-sans",
  display: "swap",
});

// Pixel face for tiny arcade labels only (P1, P2, HOT, NEW, LV, scoreboard prices); never body text or buttons.
// Not preloaded: a page downloads it only when a label on that page uses it.
const pixel = Silkscreen({
  subsets: ["latin"],
  weight: ["400", "700"],
  variable: "--font-pixel",
  display: "swap",
  preload: false,
});

export async function generateMetadata(): Promise<Metadata> {
  const brand = (await getBuildStore()).catalog.site.data.brand || "Gamer's House Store";
  return {
    metadataBase: env.NEXT_PUBLIC_SITE_URL ? new URL(env.NEXT_PUBLIC_SITE_URL.replace(/\/?$/, "/")) : undefined,
    title: { default: `${brand} · Game boosting`, template: `%s · ${brand}` },
    description:
      "Hand-played game boosting by a team of boosters. Price lists for Aion 2 and more, confirmed on Discord.",
    icons: { icon: withBase("/assets/img/favicon.png") },
    openGraph: { siteName: brand, type: "website" },
  };
}
export const viewport: Viewport = { themeColor: "#0b0d14", width: "device-width", initialScale: 1 };

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const shell = shellOf((await getBuildStore()).catalog);
  return (
    <html lang="en" dir="ltr" className={`${display.variable} ${title.variable} ${body.variable} ${pixel.variable}`}>
      <body>
        <a className="skip" href="#page">
          Skip to content
        </a>
        <Providers>
          <ShellProvider value={shell}>
            <HashRedirect />
            <SiteTheme />
            <Header logo={<JellyMark size={52} />} />
            <SideTabs />
            <main id="page">{children}</main>
            <Footer mark={<JellyMark size={72} className="foot-mark" />} />
            <AdminBottomBar />
            <CookieBanner />
            <LoginDialog />
            <ApplyDialog />
            <CartDrawer />
            <CheckoutDialog />
            <ChatFab icon={<MorphMark size={52} />} />
            <AdminLoader />
          </ShellProvider>
        </Providers>
        <Toaster />
      </body>
    </html>
  );
}
