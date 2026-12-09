"use client";
import { runItemAction, type ItemAct } from "./actions";

/** Up / down / hide / edit / delete on a storefront row, shown to editors only (legacy render.tools). */
export default function ItemTools({
  row,
  first,
  last,
  canReorder = true,
  className = "adm adm-tools",
  editLabel = "Edit",
  children,
}: {
  row: { id: string; visible: boolean; kind?: string };
  first?: boolean;
  last?: boolean;
  canReorder?: boolean;
  className?: string;
  editLabel?: string;
  children?: React.ReactNode;
}) {
  const b = (act: ItemAct, label: string, extra: { disabled?: boolean; title?: string; className?: string } = {}) => (
    <button type="button" onClick={() => void runItemAction(act, row)} {...extra}>
      {label}
    </button>
  );
  return (
    <div className={className} data-id={row.id}>
      {canReorder && (
        <>
          {b("up", "↑", { disabled: first, title: "Move up" })}
          {b("down", "↓", { disabled: last, title: "Move down" })}
        </>
      )}
      {children}
      {b("hide", row.visible ? "Hide" : "Show")}
      {b("edit", editLabel)}
      {b("del", "Delete", { className: "danger" })}
    </div>
  );
}
