"use client";
import DOMPurify from "dompurify";
import { useMemo } from "react";
import { mdLite } from "@/lib/markdown";
import { cn } from "@/lib/cn";

/** The ONE place that may set raw HTML (ESLint bans dangerouslySetInnerHTML everywhere else). Input is admin
 *  Markdown; mdLite escapes everything and adds only a few tags. In the browser DOMPurify cleans it once more. */
export function SafeHtml({ markdown, className }: { markdown: string | null | undefined; className?: string }) {
  const html = useMemo(() => {
    const h = mdLite(markdown);
    return typeof window === "undefined" ? h : DOMPurify.sanitize(h, { ADD_ATTR: ["target"] });
  }, [markdown]);
  return <div className={cn("prose", className)} dangerouslySetInnerHTML={{ __html: html }} />;
}

/** Generated SVG art (features/catalog/art): built only from numbers, validated colours and a letters-and-digits id,
 *  never from admin or client text, so it needs no sanitizer. Lives here so raw markup stays in this one file. */
export function SafeSvg({ markup, className }: { markup: string; className?: string }) {
  return (
    <svg className={className} viewBox="0 0 800 500" preserveAspectRatio="xMidYMid slice" focusable="false" aria-hidden="true" dangerouslySetInnerHTML={{ __html: markup }} />
  );
}
