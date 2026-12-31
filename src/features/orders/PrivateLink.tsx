"use client";
import { btn } from "@/components/ui/Button";
import { Icon } from "@/components/ui/Icon";
import { toast } from "@/components/ui/Toast";
import { trackLink } from "@/features/checkout/lib/order-text";
import { keyFor } from "@/lib/order-keys";
import { useClientValue } from "@/lib/use-client";

/** A guest's private tracking link (47): the order number alone shows only the game, the stage and the dates. */
export function PrivateLink({ code }: { code: string }) {
  const key = useClientValue(() => keyFor(code) ?? "", "");
  if (!key) return null;
  const copy = async () => {
    const link = trackLink(code, undefined, key);
    try {
      await navigator.clipboard.writeText(link);
      toast("Private link copied. Keep it somewhere safe.");
    } catch {
      window.prompt("Copy your private link:", link);
    }
  };
  return (
    <div className="notice" data-private-link={code}>
      <p>
        <b>Keep your private link.</b> It opens this order on any device: pay, chat, confirm. Don&apos;t share it. The
        order number alone shows only the status.
      </p>
      <button type="button" className={btn("ghost sm")} onClick={() => void copy()}>
        <Icon name="copy" size={14} /> Copy my private link
      </button>
    </div>
  );
}
