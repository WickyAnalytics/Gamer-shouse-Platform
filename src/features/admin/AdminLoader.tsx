"use client";
import dynamic from "next/dynamic";
import { useCtx } from "@/features/auth/use-ctx";

// The editor code (dialogs, saves) loads only for signed-in editors and staff, so visitors never download it.
const AdminEditors = dynamic(() => import("./AdminEditors"), { ssr: false });

export function AdminLoader() {
  const c = useCtx();
  return c.admin || c.staff ? <AdminEditors /> : null;
}
