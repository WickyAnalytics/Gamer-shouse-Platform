"use client";
import * as D from "@radix-ui/react-dialog";
import { cn } from "@/lib/cn";
import { Icon } from "./Icon";

/** Slides up from the bottom on phones and in from the end side on wide screens (legacy dialog.k-drawer). */
export function Drawer({
  open,
  onOpenChange,
  title,
  children,
  footer,
  className,
  bare,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title: React.ReactNode;
  children: React.ReactNode;
  footer?: React.ReactNode;
  className?: string;
  /** Render children as-is, without the kit header and body (the cart drawer draws the legacy .cd / .ed-head markup). */
  bare?: boolean;
}) {
  return (
    <D.Root open={open} onOpenChange={onOpenChange}>
      <D.Portal>
        <D.Overlay className="fixed inset-0 z-[80] bg-[rgba(4,2,10,.7)] backdrop-blur-[3px]" />
        <D.Content
          className={cn(
            "k-drawer ah-drawer fixed z-[81] m-0 flex max-w-screen flex-col overflow-auto p-0 text-text",
            "max-[860px]:inset-x-0 max-[860px]:bottom-0 max-[860px]:max-h-[calc(88dvh/var(--zf))] max-[860px]:w-full max-[860px]:motion-safe:animate-drawer-up",
            "min-[861px]:inset-y-0 min-[861px]:end-0 min-[861px]:h-[calc(100dvh/var(--zf))] min-[861px]:w-[min(420px,92vw)] min-[861px]:motion-safe:animate-drawer-in",
            className,
          )}
        >
          {bare ? (
            <>
              <D.Description className="sr-only">{typeof title === "string" ? title : "Panel"}</D.Description>
              {children}
            </>
          ) : (
            <>
              <div className="k-drawer-h ah-drawer-head sticky top-0 z-[1] flex items-center justify-between px-5 py-4">
                <D.Title className="ah-sheet-title">{title}</D.Title>
                <D.Close className="x ah-x" aria-label="Close">
                  <Icon name="x" />
                </D.Close>
              </div>
              <D.Description className="sr-only">{typeof title === "string" ? title : "Panel"}</D.Description>
              <div className="k-drawer-b grid gap-4 px-5 pt-4 pb-8">{children}</div>
              {footer}
            </>
          )}
        </D.Content>
      </D.Portal>
    </D.Root>
  );
}

/** Title and close button for a `bare` drawer. */
export const DrawerTitle = D.Title;
export const DrawerClose = D.Close;
