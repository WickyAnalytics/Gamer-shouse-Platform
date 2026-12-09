import Link from "next/link";
import { btn } from "@/components/ui/Button";
import { routes } from "@/lib/routes";

/** "Game not found" style message (legacy renderNotFound and friends). */
export function NotFoundBlock({ title, text, back = "Back to the store" }: { title: string; text: string; back?: string }) {
  return (
    <div className="wrap empty page-nf">
      <h1>{title}</h1>
      <p>{text}</p>
      <Link className={btn("primary")} href={routes.home()}>
        {back}
      </Link>
    </div>
  );
}
