// Small micro-interactions, skipped when the visitor asked their device for less motion (legacy app.bump etc.).
export const reduced = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;

/** Replays the "bump" animation on every element matching the selector. */
export function bump(sel: string) {
  if (reduced()) return;
  document.querySelectorAll<HTMLElement>(sel).forEach((el) => {
    el.classList.remove("bump");
    void el.offsetWidth;
    el.classList.add("bump");
  });
}
