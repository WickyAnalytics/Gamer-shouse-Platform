/** Section heading with an optional subtitle and extra controls on the right (legacy render.head). */
export function SectionHead({ title, sub, children }: { title: string; sub?: string | null; children?: React.ReactNode }) {
  return (
    <div className="sec-head">
      <div>
        <h2>{title}</h2>
        {sub ? <p>{sub}</p> : null}
      </div>
      {children}
    </div>
  );
}

export const HiddenBadge = ({ row }: { row: { visible: boolean } }) => (row.visible ? null : <span className="badge-hidden">Hidden</span>);
