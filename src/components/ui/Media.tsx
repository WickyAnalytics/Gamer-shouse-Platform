/* eslint-disable @next/next/no-img-element -- admin pictures come from any host; static export can't optimise them */
import { isVideo, mediaUrl } from "@/lib/url";
import { cn } from "@/lib/cn";

/** A picture, GIF or short looping video from an admin setting (legacy mediaEl). */
export function Media({ url, className, alt = "" }: { url?: string | null; className?: string; alt?: string }) {
  const u = mediaUrl(url);
  if (!u) return null;
  if (isVideo(u))
    return (
      <video
        className={cn("m-vid", className)}
        src={u}
        autoPlay
        muted
        loop
        playsInline
        preload="metadata"
        aria-hidden="true"
        disablePictureInPicture
      />
    );
  return <img className={className} src={u} alt={alt} loading="lazy" decoding="async" />;
}

/** An admin icon: an image link, or an emoji / up to 3 characters of text (legacy iconHtml). */
export function AdminIcon({ value, className }: { value?: string | null; className?: string }) {
  const v = String(value ?? "").trim();
  if (!v) return null;
  if (/^(https?:|data:image\/|\/|assets\/)/i.test(v)) {
    const u = mediaUrl(v);
    return u ? <img className={cn("ico", className)} src={u} alt="" loading="lazy" /> : null;
  }
  return (
    <span className={cn("ico em", className)} aria-hidden="true">
      {Array.from(v).slice(0, 3).join("")}
    </span>
  );
}
