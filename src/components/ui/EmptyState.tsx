export function EmptyState({ title, text, action }: { title: string; text?: string; action?: React.ReactNode }) {
  return (
    <div className="k-empty grid justify-items-center gap-2 rounded-[var(--r-card)] border-2 border-dashed border-line bg-bg-2 px-5 py-10 text-center text-mute">
      <h3 className="font-title text-2xl leading-[normal] text-white">{title}</h3>
      {text && <p>{text}</p>}
      {action}
    </div>
  );
}
