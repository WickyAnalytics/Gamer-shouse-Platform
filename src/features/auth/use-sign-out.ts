"use client";
import { useRouter } from "next/navigation";
import { toast } from "@/components/ui/Toast";
import { isPublic } from "@/lib/access";
import { routes } from "@/lib/routes";
import { withoutBase } from "@/lib/url";
import { signOut } from "./actions";

/** Signs out, clears what was loaded for the person, and leaves a private page for the home page. */
export function useSignOut() {
  const router = useRouter();
  return async () => {
    await signOut();
    if (!isPublic(withoutBase(window.location.pathname))) router.replace(routes.home());
    toast("Signed out");
  };
}
