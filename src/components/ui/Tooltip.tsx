import { useId } from "react";

export function Tooltip({ label, tip }: { label: string; tip: string }) {
  const id = useId();
  return (
    <span className="k-tip group relative inline-flex">
      <button
        type="button"
        aria-describedby={id}
        className="k-tip-b size-5.5 cursor-help rounded-full border border-line bg-surface-2 p-0 font-body text-[12px] leading-[normal] font-bold text-text"
      >
        {label}
      </button>
      <span
        role="tooltip"
        id={id}
        className="duration-base pointer-events-none invisible absolute start-1/2 bottom-[calc(100%+8px)] z-30 w-max max-w-65 -translate-x-1/2 rounded-sm border border-line bg-[#1d1540] px-3 py-2 font-body text-sm/[1.45] font-normal text-text opacity-0 shadow-2 transition-opacity group-focus-within:visible group-focus-within:opacity-100 group-hover:visible group-hover:opacity-100 rtl:translate-x-1/2"
      >
        {tip}
      </span>
    </span>
  );
}
