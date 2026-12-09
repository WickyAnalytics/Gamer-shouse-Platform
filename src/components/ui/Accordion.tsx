export const accClass = "k-acc group border-b border-line";
export const accSummaryClass =
  "flex cursor-pointer list-none justify-between gap-3 py-4 font-semibold after:text-xl/none after:text-accent after:content-['+'] group-open:after:content-['−'] [&::-webkit-details-marker]:hidden";

export function Accordion({ items }: { items: Array<[question: string, answer: React.ReactNode]> }) {
  return (
    <>
      {items.map(([q, a], i) => (
        <details key={i} className={accClass}>
          <summary className={accSummaryClass}>
            {q}
          </summary>
          <p className="pb-4 text-mute">{a}</p>
        </details>
      ))}
    </>
  );
}
