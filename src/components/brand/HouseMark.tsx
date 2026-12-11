import { useId } from "react";

/* The Gamers House mark: a house wearing a headset. Its outline forms a G (left) and an H (right).
   One drawing holds both faces: the mascot (eyes, cheeks, smile) and the GH letters. CSS in styles/brand.css decides
   which one shows and animates between them (.hm-morph = in place, used by the chat button;
   .hm-jelly = squash and spin to the back side, used by the header logo). Decorative: always aria-hidden. */
const OUT = "#0B0D14";
const WALLS = "M34 100 V54 L64 31 L94 54 V100";
const FLOOR = "M34 100 H94";
const GH = ["M62 100 H34", "M50 78 H62 V100", "M72 100 V70", "M72 82 H94"];
const ARC = "M18 80 C18 40 38 16 64 16 C90 16 110 40 110 80";
const CORD = "M110 97 Q110 115 88 116";
const line = { fill: "none", strokeLinecap: "round", strokeLinejoin: "round" } as const;

function HouseSvg({ size, play = false }: { size: number; play?: boolean }) {
  const raw = useId().replace(/[^a-zA-Z0-9]/g, "");
  const g = `hm${raw}g`;
  const h = `hm${raw}h`;
  const f = `hm${raw}f`;
  return (
    <svg className="hm-svg" width={size} height={size} viewBox="0 0 128 128" aria-hidden="true" focusable="false">
      <defs>
        {/* user-space units: object-bbox gradients don't paint perfectly straight strokes (the floor, the H) */}
        <linearGradient id={g} gradientUnits="userSpaceOnUse" x1="30" y1="0" x2="98" y2="0">
          <stop offset="0" stopColor="#B08AF5" />
          <stop offset=".45" stopColor="#8E6BEA" />
          <stop offset=".75" stopColor="#5E86EC" />
          <stop offset="1" stopColor="#4C8BF0" />
        </linearGradient>
        <linearGradient id={h} gradientUnits="userSpaceOnUse" x1="9" y1="0" x2="119" y2="0">
          <stop offset="0" stopColor="#7A4BC8" />
          <stop offset="1" stopColor="#3A6CC4" />
        </linearGradient>
        <linearGradient id={f} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" stopColor="#F4EFFF" />
          <stop offset="1" stopColor="#CFDBFF" />
        </linearGradient>
      </defs>
      <g className="hm-bob">
        <rect x="83" y="30" width="10" height="16" rx="2" fill={`url(#${h})`} stroke={OUT} strokeWidth="3" />
        <g className="hm-puff">
          <circle cx="88" cy="22" r="4" fill="#E9E4FA" stroke={OUT} strokeWidth="2" />
          <circle cx="94" cy="15" r="3" fill="#E9E4FA" stroke={OUT} strokeWidth="2" />
        </g>
        <path d={ARC} {...line} stroke={OUT} strokeWidth="12" />
        <path d={ARC} {...line} stroke={`url(#${h})`} strokeWidth="7" />
        <path d="M30 50 C36 34 46 26 56 23" {...line} stroke="#fff" strokeWidth="2.5" opacity=".55" />
        <rect x="9" y="64" width="19" height="34" rx="9.5" fill={`url(#${h})`} stroke={OUT} strokeWidth="3" />
        <rect x="100" y="64" width="19" height="34" rx="9.5" fill={`url(#${h})`} stroke={OUT} strokeWidth="3" />
        <rect x="13" y="70" width="4" height="12" rx="2" fill="#fff" opacity=".45" />
        <rect x="104" y="70" width="4" height="12" rx="2" fill="#fff" opacity=".45" />
        <path d={CORD} {...line} stroke={OUT} strokeWidth="8.5" />
        <path d={CORD} {...line} stroke={`url(#${h})`} strokeWidth="4.5" />
        <g className="hm-mic">
          <rect x="70" y="109" width="20" height="13" rx="6.5" fill="#FFD23F" stroke={OUT} strokeWidth="2.5" />
          <path
            d="M75 113.5 v4 M80 113.5 v4 M85 113.5 v4"
            stroke={OUT}
            strokeWidth="1.6"
            strokeLinecap="round"
            opacity=".55"
          />
        </g>
        <path className="hm-fill" d={`${WALLS} Z`} fill={`url(#${f})`} />
        <path d={WALLS} {...line} stroke={OUT} strokeWidth="14" />
        <path className="hm-floor" pathLength={1} d={FLOOR} {...line} stroke={OUT} strokeWidth="14" />
        {GH.map((d) => (
          <path key={`o${d}`} className="hm-gh" pathLength={1} d={d} {...line} stroke={OUT} strokeWidth="14" />
        ))}
        <path d={WALLS} {...line} stroke={`url(#${g})`} strokeWidth="9" />
        <path className="hm-floor" pathLength={1} d={FLOOR} {...line} stroke={`url(#${g})`} strokeWidth="9" />
        {GH.map((d) => (
          <path key={d} className="hm-gh" pathLength={1} d={d} {...line} stroke={`url(#${g})`} strokeWidth="9" />
        ))}
        <path d="M40 56 L64 37.5" {...line} stroke="#fff" strokeWidth="2.5" opacity=".6" />
        <g className="hm-win">
          <path
            d="M47 66 v-6 a5 5 0 0 1 10 0 v6z M71 66 v-6 a5 5 0 0 1 10 0 v6z"
            fill="#FFD23F"
            stroke={OUT}
            strokeWidth="2"
          />
        </g>
        <g className="hm-face">
          <path
            className="hm-brow"
            d="M46 50 Q52 46 58 49 M70 49 Q76 46 82 50"
            {...line}
            stroke={OUT}
            strokeWidth="2.6"
          />
          <g className="hm-eye hm-eye-l">
            <ellipse cx="52" cy="62" rx="7.5" ry="9" fill="#fff" stroke={OUT} strokeWidth="2.4" />
          </g>
          <g className="hm-eye hm-eye-r">
            <ellipse cx="76" cy="62" rx="7.5" ry="9" fill="#fff" stroke={OUT} strokeWidth="2.4" />
          </g>
          <g className="hm-pup">
            <circle cx="53" cy="63.5" r="4" fill={OUT} />
            <circle cx="77" cy="63.5" r="4" fill={OUT} />
            <circle cx="54.6" cy="61.6" r="1.3" fill="#fff" />
            <circle cx="78.6" cy="61.6" r="1.3" fill="#fff" />
          </g>
          <ellipse cx="44" cy="77" rx="4.5" ry="2.6" fill="#FF8FB8" opacity=".75" />
          <ellipse cx="84" cy="77" rx="4.5" ry="2.6" fill="#FF8FB8" opacity=".75" />
          <g className="hm-mouth">
            <path d="M55 78 Q64 92 73 78 Z" fill="#3A1030" stroke={OUT} strokeWidth="2.4" strokeLinejoin="round" />
            <path d="M59.5 85 Q64 82.5 68.5 85 Q64 89 59.5 85Z" fill="#FF6F91" />
            <path d="M58 78.6 H70 V80.4 Q64 81.4 58 80.4Z" fill="#fff" />
          </g>
          {play ? (
            <g className="hm-wow">
              <ellipse cx="64" cy="83" rx="5.5" ry="7" fill="#3A1030" stroke={OUT} strokeWidth="2.4" />
              <ellipse cx="64" cy="86" rx="3" ry="2.6" fill="#FF6F91" />
            </g>
          ) : null}
        </g>
      </g>
    </svg>
  );
}

/** Header logo: the mascot looks around, squashes like jelly and spins round to its GH side, then back. */
export function JellyMark({ size = 56, className }: { size?: number; className?: string }) {
  return (
    <span
      className={`hm-jelly${className ? ` ${className}` : ""}`}
      style={{ width: size, height: size }}
      aria-hidden="true"
    >
      <span className="hm-jin">
        <span className="hm-side hm-front">
          <HouseSvg size={size} />
        </span>
        <span className="hm-side hm-back">
          <HouseSvg size={size} />
        </span>
      </span>
    </span>
  );
}

/** Chat button icon: the mascot turns into the GH letters in place and back. */
export function MorphMark({ size = 56, className }: { size?: number; className?: string }) {
  return (
    <span
      className={`hm-morph${className ? ` ${className}` : ""}`}
      style={{ width: size, height: size }}
      aria-hidden="true"
    >
      <HouseSvg size={size} />
    </span>
  );
}

/** The house in the middle of "Select your mode" (home): no idle loop; the page moves its eyes to follow the mouse,
 *  gives it a :O face over Boosting or Marketplace and rolls it on click (Hero.tsx sets the classes and CSS variables). */
export function PlayMark({ size = 56, className }: { size?: number; className?: string }) {
  return (
    <span className={`hm-play${className ? ` ${className}` : ""}`} style={{ width: size, height: size }} aria-hidden="true">
      <HouseSvg size={size} play />
    </span>
  );
}
