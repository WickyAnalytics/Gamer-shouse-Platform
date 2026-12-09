// Generated, animated key art for games and teams that have no uploaded image (legacy art.js, same pictures).
// Every scene is deterministic (same game, same picture), tinted by the game colour, and drawn as inline SVG.
// Uploading a cover or banner in the game editor replaces it. Only numbers, validated #rrggbb colours and the id
// prefix (letters/digits) go into the markup, so it is safe to set as SVG content (see SafeSvg).
const THEMES = ["fantasy", "arena", "frontier", "cyber", "cosmos"] as const;
export type Theme = (typeof THEMES)[number];
const NAMES: Record<string, Theme> = { "fantasy realm": "fantasy", arena: "arena", frontier: "frontier", "cyber city": "cyber", cosmos: "cosmos" };
const hash = (s: unknown) => { let h = 2166136261; for (const c of String(s)) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); } return h >>> 0; };
const prng = (seed: number) => () => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const rgb = (h0: string): number[] => { const h = /^#[0-9a-f]{6}$/i.test(h0 || "") ? h0 : "#a855ff"; return [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)); };
const mix = (a: string, b: string, t: number) => { const x = rgb(a), y = rgb(b); return "#" + x.map((v, i) => Math.round(v + ((y[i] ?? 0) - v) * t).toString(16).padStart(2, "0")).join(""); };
const hueShift = (hex: string, deg: number) => { const [r = 0, g = 0, b = 0] = rgb(hex).map(v => v / 255); const mx = Math.max(r, g, b), mn = Math.min(r, g, b), l = (mx + mn) / 2, d = mx - mn; let h = 0, s = 0;
  if (d) { s = d / (1 - Math.abs(2 * l - 1)); h = mx === r ? ((g - b) / d) % 6 : mx === g ? (b - r) / d + 2 : (r - g) / d + 4; h *= 60; } h = (h + deg + 360) % 360;
  const c = (1 - Math.abs(2 * l - 1)) * s, x = c * (1 - Math.abs(((h / 60) % 2) - 1)), m = l - c / 2, [R, G, B] = h < 60 ? [c, x, 0] : h < 120 ? [x, c, 0] : h < 180 ? [0, c, x] : h < 240 ? [0, x, c] : h < 300 ? [x, 0, c] : [c, 0, x];
  return "#" + [R, G, B].map(v => Math.round((v + m) * 255).toString(16).padStart(2, "0")).join(""); };
const f = (n: number) => Math.round(n * 10) / 10;

const HINTS: Array<[RegExp, Theme]> = [[/aion|warcraft|\bwow\b|lineage|elder|diablo|path of|lost ark|throne|guild wars|runescape|maple|black desert|fantasy|dragon/i, "fantasy"], [/league|valorant|dota|overwatch|apex|fortnite|counter|\bcs\b|rainbow|arena|smite|rocket/i, "arena"],
  [/gta|red dead|fallout|wasteland|destiny|rust|dayz|escape|western|desert|frontier|survival/i, "frontier"], [/cyber|nier|ghost|neon|matrix|robo|tech|punk/i, "cyber"], [/space|star|\beve\b|no man|sky|elite|galaxy|cosmos/i, "cosmos"]];
export type ArtData = { art?: string; name?: string; slug?: string; accent?: string };
export const themeOf = (d: ArtData): Theme => { const k = NAMES[String(d.art || "").toLowerCase()]; if (k) return k; const h = HINTS.find(([re]) => re.test(`${d.name || ""} ${d.slug || ""}`)); return h ? h[1] : THEMES[hash(d.slug || d.name) % THEMES.length]!; };

function ridge(r: () => number, y0: number, amp: number, n = 16, w = 800) { let p = `M0 500 L0 ${f(y0)}`; for (let i = 0; i <= n; i++) p += ` L${f(i * w / n)} ${f(y0 - r() * amp)}`; return p + " L800 500 Z"; }

type Pal = ReturnType<typeof palette>;
type Scene = (r: () => number, c: Pal, id: string) => string;
const scenes: Record<Theme, Scene> = {
  fantasy(r, c, id) {
    const sx = 480 + r() * 160, sy = 120 + r() * 50, stars = Array.from({ length: 46 }, () => `<circle class="tw" style="animation-delay:${f(r() * 4)}s" cx="${f(r() * 800)}" cy="${f(r() * 270)}" r="${f(0.6 + r() * 1.4)}" fill="#fff"/>`).join("");
    const towers = Array.from({ length: 5 }, (_, i) => { const x = 60 + i * 150 + r() * 60, h = 70 + r() * 90, w = 22 + r() * 16; return `<path d="M${f(x)} 500 V${f(430 - h)} L${f(x + w / 2)} ${f(405 - h)} L${f(x + w)} ${f(430 - h)} V500Z"/>`; }).join("");
    const isle = (x: number, y: number, s: number, dl: number) => `<g class="fl" style="animation-delay:${dl}s" transform="translate(${x} ${y}) scale(${s})"><path d="M-70 0 Q0 -26 70 0 L40 14 Q20 46 0 66 Q-20 46 -40 14Z" fill="${c.d3}"/><path d="M-70 0 Q0 -26 70 0 Q0 8 -70 0Z" fill="${c.d2}"/><path d="M-12 -14 V-44 L0 -56 L12 -44 V-14Z" fill="${c.d3}"/></g>`;
    return `<defs><linearGradient id="${id}s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${c.sky1}"/><stop offset=".62" stop-color="${c.sky2}"/><stop offset="1" stop-color="${c.sky3}"/></linearGradient>
      <radialGradient id="${id}o"><stop offset="0" stop-color="${c.glow}" stop-opacity=".95"/><stop offset=".45" stop-color="${c.glow}" stop-opacity=".25"/><stop offset="1" stop-color="${c.glow}" stop-opacity="0"/></radialGradient></defs>
      <rect width="800" height="500" fill="url(#${id}s)"/>${stars}
      <g class="orb"><circle cx="${f(sx)}" cy="${f(sy)}" r="190" fill="url(#${id}o)"/><circle cx="${f(sx)}" cy="${f(sy)}" r="62" fill="${c.glow}"/><circle cx="${f(sx)}" cy="${f(sy)}" r="62" fill="none" stroke="#fff" stroke-opacity=".35" stroke-width="2"/></g>
      ${isle(f(120 + r() * 120), 150 + r() * 40, 0.8, 0)}${isle(f(600 + r() * 120), 230 + r() * 40, 0.55, -3)}
      <g class="dr1"><path d="${ridge(r, 330, 90)}" fill="${c.m1}"/></g><g class="dr2"><path d="${ridge(r, 380, 80)}" fill="${c.m2}"/></g>
      <g fill="${c.d1}">${towers}</g><path d="${ridge(r, 445, 40, 22)}" fill="${c.d1}"/>
      <ellipse class="mist" cx="220" cy="430" rx="320" ry="26" fill="#fff" opacity=".07"/><ellipse class="mist m2" cx="620" cy="455" rx="300" ry="22" fill="#fff" opacity=".06"/>`;
  },
  arena(r, c, id) {
    const hex = 38, beams = [0, 1, 2].map(i => `<polygon class="beam" style="animation-delay:${i * -2.3}s" points="${f(120 + i * 270 + r() * 60)},0 ${f(190 + i * 270 + r() * 60)},0 ${f(400 + i * 180)},500 ${f(240 + i * 180)},500" fill="url(#${id}b)"/>`).join("");
    const blade = (rot: number) => `<g transform="rotate(${rot} 400 250)"><polygon points="400,40 414,250 400,300 386,250" fill="#fff" opacity=".9"/><polygon points="400,40 414,250 400,300" fill="${c.glow}"/><rect x="368" y="296" width="64" height="9" rx="4" fill="${c.d3}"/></g>`;
    return `<defs><radialGradient id="${id}s" cx=".5" cy=".5" r=".75"><stop offset="0" stop-color="${c.sky1}"/><stop offset="1" stop-color="${c.sky3}"/></radialGradient><linearGradient id="${id}b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${c.glow}" stop-opacity=".5"/><stop offset="1" stop-color="${c.glow}" stop-opacity="0"/></linearGradient>
      <pattern id="${id}h" width="${hex * 1.5}" height="${f(hex * 1.732)}" patternUnits="userSpaceOnUse"><path d="M0 ${f(hex * .866)} L${hex * .5} 0 H${hex * 1.5} L${hex * 2} ${f(hex * .866)} L${hex * 1.5} ${f(hex * 1.732)} H${hex * .5}Z" fill="none" stroke="${c.glow}" stroke-opacity=".16"/></pattern></defs>
      <rect width="800" height="500" fill="url(#${id}s)"/><rect class="dr1" x="-60" width="920" height="500" fill="url(#${id}h)"/>${beams}
      <g class="orb"><circle cx="400" cy="250" r="168" fill="none" stroke="${c.glow}" stroke-opacity=".5" stroke-width="2"/><circle cx="400" cy="250" r="128" fill="${c.sky2}" fill-opacity=".7" stroke="${c.glow}" stroke-width="3"/></g>
      <g class="spin" style="transform-origin:400px 250px"><circle cx="400" cy="250" r="150" fill="none" stroke="#fff" stroke-opacity=".35" stroke-width="2" stroke-dasharray="3 18"/></g>
      ${blade(32)}${blade(-32)}<path d="M0 500 L0 440 L180 410 L400 450 L620 410 L800 440 V500Z" fill="${c.d1}"/>`;
  },
  frontier(r, c, id) {
    const birds = Array.from({ length: 4 }, (_, i) => `<path class="bird" style="animation-delay:${-i * 4.5}s;--y:${f(70 + r() * 90)}px" d="M0 0 q8 -8 16 0 q8 -8 16 0" fill="none" stroke="${c.d1}" stroke-width="2.4" stroke-linecap="round"/>`).join("");
    return `<defs><linearGradient id="${id}s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${c.sky1}"/><stop offset=".55" stop-color="${c.warm}"/><stop offset="1" stop-color="${c.sky3}"/></linearGradient><radialGradient id="${id}o"><stop offset="0" stop-color="#fff" stop-opacity=".9"/><stop offset=".3" stop-color="${c.glow}" stop-opacity=".6"/><stop offset="1" stop-color="${c.glow}" stop-opacity="0"/></radialGradient></defs>
      <rect width="800" height="500" fill="url(#${id}s)"/><g class="orb"><circle cx="${f(300 + r() * 220)}" cy="290" r="220" fill="url(#${id}o)"/><circle cx="${f(300 + r() * 0)}" cy="0" r="0"/></g>
      <g transform="translate(0 0)">${birds}</g>
      <g class="dr1"><path d="${ridge(r, 330, 70, 12)}" fill="${c.m1}"/></g><g class="dr2"><path d="${ridge(r, 385, 60, 14)}" fill="${c.m2}"/></g><path d="${ridge(r, 440, 50, 18)}" fill="${c.d1}"/>
      <path d="M0 500 L0 470 Q200 440 400 478 T800 462 V500Z" fill="${c.d3}"/>`;
  },
  cyber(r, c, id) {
    const bars = Array.from({ length: 17 }, (_, i) => { const h = 60 + r() * 190, x = i * 50 - 10, w = 38 + r() * 12; const wins = Array.from({ length: Math.floor(h / 22) }, (_, k) => r() > 0.55 ? `<rect x="${f(x + 7 + (k % 2) * 16)}" y="${f(430 - h + 8 + k * 18)}" width="6" height="8" fill="${r() > .5 ? c.glow : "#fff"}" opacity=".75" class="tw" style="animation-delay:${f(r() * 5)}s"/>` : "").join(""); return `<rect x="${f(x)}" y="${f(430 - h)}" width="${f(w)}" height="${f(h)}" fill="${c.d1}"/>${wins}`; }).join("");
    const lines = Array.from({ length: 13 }, (_, i) => `<line x1="${f(400 + (i - 6) * 28)}" y1="430" x2="${f(400 + (i - 6) * 150)}" y2="500" stroke="${c.glow}" stroke-opacity=".5"/>`).join("") + [440, 452, 468, 490].map(y => `<line x1="0" y1="${y}" x2="800" y2="${y}" stroke="${c.glow}" stroke-opacity=".4"/>`).join("");
    return `<defs><linearGradient id="${id}s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${c.sky1}"/><stop offset=".7" stop-color="${c.warm}"/><stop offset="1" stop-color="${c.sky3}"/></linearGradient><linearGradient id="${id}o" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="${c.glow}"/></linearGradient>
      <mask id="${id}m"><rect width="800" height="500" fill="#fff"/>${[0, 1, 2, 3, 4, 5].map(i => `<rect x="0" y="${200 + i * 26}" width="800" height="${3 + i * 1.6}" fill="#000"/>`).join("")}</mask></defs>
      <rect width="800" height="500" fill="url(#${id}s)"/><g class="orb"><circle cx="400" cy="270" r="120" fill="url(#${id}o)" mask="url(#${id}m)"/></g>${bars}<rect y="430" width="800" height="70" fill="${c.sky3}"/>${lines}
      <rect class="scan" width="800" height="3" fill="#fff" opacity=".12"/>`;
  },
  cosmos(r, c, id) {
    const stars = Array.from({ length: 90 }, () => `<circle class="tw" style="animation-delay:${f(r() * 5)}s" cx="${f(r() * 800)}" cy="${f(r() * 500)}" r="${f(0.5 + r() * 1.5)}" fill="#fff"/>`).join("");
    const neb = Array.from({ length: 4 }, (_, i) => `<circle class="mist ${i % 2 ? "m2" : ""}" cx="${f(100 + r() * 600)}" cy="${f(80 + r() * 340)}" r="${f(110 + r() * 120)}" fill="${i % 2 ? c.warm : c.glow}" opacity=".22" filter="url(#${id}f)"/>`).join("");
    const px = f(470 + r() * 200), py = f(210 + r() * 90);
    return `<defs><radialGradient id="${id}s" cx=".3" cy=".2" r="1"><stop offset="0" stop-color="${c.sky2}"/><stop offset="1" stop-color="${c.sky3}"/></radialGradient><filter id="${id}f" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="46"/></filter>
      <radialGradient id="${id}p" cx=".35" cy=".3"><stop offset="0" stop-color="${c.m1}"/><stop offset=".6" stop-color="${c.d3}"/><stop offset="1" stop-color="${c.sky3}"/></radialGradient></defs>
      <rect width="800" height="500" fill="url(#${id}s)"/>${neb}${stars}
      <g class="fl" transform="translate(${px} ${py})"><ellipse rx="190" ry="40" transform="rotate(-18)" fill="none" stroke="${c.glow}" stroke-opacity=".5" stroke-width="7"/><circle r="92" fill="url(#${id}p)"/><ellipse rx="190" ry="40" transform="rotate(-18)" fill="none" stroke="${c.glow}" stroke-width="7" stroke-dasharray="300 700" stroke-dashoffset="-200" opacity=".9"/></g>
      <line class="comet" x1="0" y1="0" x2="130" y2="-44" stroke="#fff" stroke-width="2.5" stroke-linecap="round"/>`;
  },
};

// palette derived from the game colour
function palette(acc: string, theme: Theme) {
  const base = "#07050f", warm = hueShift(acc, theme === "frontier" ? -40 : theme === "cyber" ? 60 : 48);
  return { glow: mix(acc, "#ffffff", 0.22), warm: mix(warm, base, theme === "cyber" ? 0.45 : 0.55), sky1: mix(acc, base, 0.78), sky2: mix(acc, base, 0.55), sky3: mix(acc, base, 0.9),
    m1: mix(acc, base, 0.62), m2: mix(acc, base, 0.76), d1: mix(acc, base, 0.9), d2: mix(acc, base, 0.82), d3: mix(acc, base, 0.7) };
}

// gameArt(game data) → <div class="gart"> with the animated scene. Use it as a background layer.

/** The inner markup of <svg viewBox="0 0 800 500"> for a game. idPrefix must be letters and digits only. */
export function gameArtSvg(d: ArtData, idPrefix: string): { theme: Theme; svg: string } {
  const theme = themeOf(d), seed = hash((d.slug || d.name || "game") + theme), acc = /^#[0-9a-f]{6}$/i.test(d.accent || "") ? (d.accent as string) : "#a855ff";
  return { theme, svg: scenes[theme](prng(seed), palette(acc, theme), idPrefix.replace(/[^a-z0-9]/gi, "") + "-") };
}

/** Initials and hue for a team without a logo (legacy teamBadge). */
export function teamBadgeOf(name0: unknown) {
  const name = String(name0 || "?");
  const ini = (Array.from(name.replace(/[^\p{L}\p{N} ]/gu, "").split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join("") || "?").join("") || "?").toUpperCase();
  return { ini, hue: hash(name) % 360 };
}
