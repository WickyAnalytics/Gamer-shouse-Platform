"use client";
import * as T from "@radix-ui/react-tabs";
import { cn } from "@/lib/cn";

// Arcade House tabs (styles/arcade.css): a pill rail, the active tab is a white sticker.
const list = "k-tabs ah-tabs";
const tab = "ah-tab";

/** Tabs with panels (Radix: arrow keys, roving focus). */
export function Tabs({
  label,
  items,
  value,
  onValueChange,
  defaultValue,
}: {
  label: string;
  items: Array<{ key: string; label: React.ReactNode; content: React.ReactNode }>;
  value?: string;
  onValueChange?: (v: string) => void;
  defaultValue?: string;
}) {
  return (
    <T.Root value={value} onValueChange={onValueChange} defaultValue={defaultValue ?? items[0]?.key}>
      <T.List aria-label={label} className={list}>
        {items.map((i) => (
          <T.Trigger key={i.key} value={i.key} className={tab}>
            {i.label}
          </T.Trigger>
        ))}
      </T.List>
      {items.map((i) => (
        <T.Content key={i.key} value={i.key}>
          {i.content}
        </T.Content>
      ))}
    </T.Root>
  );
}

/** A tab strip that only reports the choice (the page shows the result itself, e.g. deal tabs, admin sections). */
export function TabBar<K extends string>({
  label,
  items,
  value,
  onChange,
  className,
}: {
  label: string;
  items: ReadonlyArray<readonly [K, React.ReactNode]>;
  value: K;
  onChange: (k: K) => void;
  className?: string;
}) {
  return (
    <div role="tablist" aria-label={label} className={cn(list, className)}>
      {items.map(([k, l]) => (
        <button
          key={k}
          type="button"
          role="tab"
          aria-selected={k === value}
          data-tab={k}
          className={cn(tab, k === value && "on")}
          onClick={() => onChange(k)}
        >
          {l}
        </button>
      ))}
    </div>
  );
}
