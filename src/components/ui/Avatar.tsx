/* eslint-disable @next/next/no-img-element -- admin/client pictures come from any host; static export can't optimise them */
import { mediaUrl } from "@/lib/url";

export function Avatar({ name, url, size = 40 }: { name?: string | null; url?: string | null; size?: number }) {
  const u = mediaUrl(url);
  if (u)
    return (
      <img
        className="k-avatar flex-none rounded-full object-cover"
        src={u}
        alt=""
        width={size}
        height={size}
        loading="lazy"
        style={{ width: size, height: size }}
      />
    );
  return (
    <span
      className="k-avatar ph inline-grid flex-none place-items-center rounded-full bg-linear-135 from-site to-blue font-display font-bold text-white"
      style={{ width: size, height: size, fontSize: size * 0.45 }}
      aria-hidden="true"
    >
      {String(name || "?")
        .trim()
        .slice(0, 1)
        .toUpperCase()}
    </span>
  );
}
