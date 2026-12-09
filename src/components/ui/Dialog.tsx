"use client";
import * as D from "@radix-ui/react-dialog";
import { cn } from "@/lib/cn";
import { Icon } from "./Icon";

/** Modal dialog: focus stays inside, Escape closes (legacy <dialog class="modal">). */
export function Dialog({
  open,
  onOpenChange,
  title,
  description,
  children,
  className,
  small = false,
  hideTitle = false,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title: React.ReactNode;
  description?: React.ReactNode;
  children: React.ReactNode;
  className?: string;
  small?: boolean;
  hideTitle?: boolean;
}) {
  return (
    <D.Root open={open} onOpenChange={onOpenChange}>
      <D.Portal>
        <D.Overlay className="fixed inset-0 z-[90] bg-[rgba(4,2,12,.8)] backdrop-blur-[5px]" />
        <D.Content
          aria-describedby={description ? undefined : undefined}
          className={cn(
            "modal fixed start-1/2 top-1/2 z-[91] max-h-[calc(100dvh/var(--zf)-24px)] w-[min(720px,calc(100vw-24px))] -translate-x-1/2 -translate-y-1/2 overflow-auto rounded-lg border border-line bg-bg-2 p-6 text-text shadow-2 rtl:translate-x-1/2",
            small && "small w-[min(440px,calc(100vw-24px))]",
            className,
          )}
        >
          <div className="mb-4 flex items-start justify-between gap-3">
            <D.Title className={cn("font-display text-2xl font-bold", hideTitle && "sr-only")}>{title}</D.Title>
            <D.Close
              className="x cursor-pointer rounded-sm border border-line bg-transparent p-1.5 text-text"
              aria-label="Close"
            >
              <Icon name="x" />
            </D.Close>
          </div>
          {description ? (
            <D.Description className="mb-4 text-mute">{description}</D.Description>
          ) : (
            <D.Description className="sr-only">{typeof title === "string" ? title : "Dialog"}</D.Description>
          )}
          {children}
        </D.Content>
      </D.Portal>
    </D.Root>
  );
}

/** A modal whose content draws its own frame (legacy `dialog.modal` + `.dlg-form`): checkout, editors. Put a
 *  <ModalTitle> inside; <ModalClose> is the round × button. Focus stays inside, Escape closes. */
export function Modal({
  open,
  onOpenChange,
  children,
  label,
  className,
  style,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  children: React.ReactNode;
  label?: string;
  className?: string;
  style?: React.CSSProperties;
}) {
  return (
    <D.Root open={open} onOpenChange={onOpenChange}>
      <D.Portal>
        <D.Overlay className="fixed inset-0 z-[90] bg-[rgba(4,2,12,.8)] backdrop-blur-[5px]" />
        <D.Content
          aria-describedby={undefined}
          aria-label={label}
          style={style}
          className={cn(
            "modal fixed start-1/2 top-1/2 z-[91] max-h-[calc(100dvh/var(--zf))] max-w-screen -translate-x-1/2 -translate-y-1/2 text-text outline-none rtl:translate-x-1/2",
            className,
          )}
        >
          {children}
        </D.Content>
      </D.Portal>
    </D.Root>
  );
}
export const ModalTitle = D.Title;
export function ModalClose({ label = "Close" }: { label?: string }) {
  return (
    <D.Close className="x" aria-label={label}>
      ×
    </D.Close>
  );
}
