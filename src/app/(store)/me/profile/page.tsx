import type { Metadata } from "next";
import { MyProfilePage } from "@/features/account/MyProfilePage";

export const metadata: Metadata = { title: "My public profile", robots: { index: false }, alternates: { canonical: "me/profile/" } };
export default function Page() {
  return <MyProfilePage />;
}
