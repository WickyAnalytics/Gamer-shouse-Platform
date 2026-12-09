"use client";
// Editor controls inside public pages. They load only for editors (next/dynamic), so visitors never download them.
import dynamic from "next/dynamic";
import { useCtx } from "@/features/auth/use-ctx";
import { runAdminAction, type AdminAction } from "./actions";

const Tools = dynamic(() => import("./ItemTools"), { ssr: false });

export function ItemTools(props: React.ComponentProps<typeof Tools>) {
  const { admin } = useCtx();
  return admin ? <Tools {...props} /> : null;
}

/** "+ Add game" style button (legacy render.addBtn) and other editor buttons. */
export function AdminButton({
  action,
  arg,
  children,
  className = "adm adm-add",
  disabled,
}: {
  action: AdminAction;
  arg?: unknown;
  children: React.ReactNode;
  className?: string;
  disabled?: boolean;
}) {
  const { admin } = useCtx();
  if (!admin) return null;
  return (
    <button type="button" className={className} disabled={disabled} onClick={() => void runAdminAction(action, arg)}>
      {children}
    </button>
  );
}
