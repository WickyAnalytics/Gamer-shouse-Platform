import type { Metadata } from "next";
import { Suspense } from "react";
import { TrackPage } from "@/features/orders/TrackPage";

export const metadata: Metadata = { title: "Track order", description: "Track your order with its order number.", robots: { index: false }, alternates: { canonical: "track/" } };
export default function Page() {
  return (
    <Suspense
      fallback={
        <div className="wrap narrow track" style={{ minHeight: "70vh" }} aria-busy="true">
          <h1>Track your order</h1>
          <p className="lead">Enter the order number you received when you placed it.</p>
        </div>
      }
    >
      <TrackPage />
    </Suspense>
  );
}
