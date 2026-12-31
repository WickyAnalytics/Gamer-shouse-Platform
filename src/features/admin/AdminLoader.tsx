"use client";
import dynamic from "next/dynamic";
import { useCtx } from "@/features/auth/use-ctx";

// The editor code (dialogs, saves) loads only for signed-in editors and staff, so visitors never download it.
const AdminEditors = dynamic(() => import("./AdminEditors"), { ssr: false });
// A plain booster is not staff (47) but uses the proof dialogs in /jobs/: only the dialog window, no editors.
const Dialogs = dynamic(() => import("./dialog-host").then((m) => m.DialogHost), { ssr: false });

export function AdminLoader() {
  const c = useCtx();
  if (c.admin || c.staff) return <AdminEditors />;
  return c.booster ? <Dialogs /> : null;
}
