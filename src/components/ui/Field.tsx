import type { ReactNode } from "react";
import { cn } from "@/lib/cn";

/** Label + control + hint/error. Inputs, selects and textareas get their look from the base layer. */
export function Field({
  label,
  hint,
  error,
  children,
  className,
}: {
  label: ReactNode;
  hint?: ReactNode;
  error?: string;
  children: ReactNode;
  className?: string;
}) {
  return (
    <label className={cn("grid gap-1.5", className)}>
      <span>{label}</span>
      {children}
      {hint && <small className="text-[13px] text-mute">{hint}</small>}
      {error && (
        <small role="alert" className="text-[13px] text-danger">
          {error}
        </small>
      )}
    </label>
  );
}
