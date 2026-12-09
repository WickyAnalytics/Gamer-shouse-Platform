export function EmptyState({ title, text, action }: { title: string; text?: string; action?: React.ReactNode }) {
  return (
    <div className="k-empty grid justify-items-center gap-2 rounded-lg border border-dashed border-line px-5 py-10 text-center text-mute">
      <h3 className="font-display text-xl leading-[normal] font-bold text-text">{title}</h3>
      {text && <p>{text}</p>}
      {action}
    </div>
  );
}
