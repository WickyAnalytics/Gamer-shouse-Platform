import type { Metadata } from "next";
import { Suspense } from "react";
import { OfferPage } from "@/features/offers/OfferPage";

export const metadata: Metadata = { title: "Custom service", description: "A custom service from one of our boosters.", robots: { index: false }, alternates: { canonical: "offer/" } };
export default function Page() {
  return (
    <Suspense
      fallback={
        <div className="wrap narrow" style={{ minHeight: "70vh" }} aria-busy="true">
          <h1>Custom service</h1>
        </div>
      }
    >
      <OfferPage />
    </Suspense>
  );
}
