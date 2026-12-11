# Arcade House: the Gamers House design system

Living document. Stage 1 of the redesign (2026-12-11): audit of the current look and the proposed system.
The style board is the `/design` page. Pictures: `docs/design/shots/before/` (live site, 2026-12-11) and
`docs/design/shots/stage-1/` (the new `/design` board). File names are `<page>-<width>.jpg` at 390, 768 and 1440 px.
Take new shots with `node tools/design-shots.mjs <site-url> <folder> [page …]`.

## 1. The idea in one line

**One house, two worlds.** Boosting is Player 1 on the **left** (violet). Marketplace is Player 2 on the **right**
(blue). Home is the house in the middle, like an arcade "Select your mode" screen. Neon on dark, chunky cut-out
stickers, a bit goofy, and always clear about price, payment and what happens next.

## 2. Audit: where the old and new looks clash

Today three layers paint the site: the old purple v8 look (`src/styles/legacy/10…95-*.css`, 1,519 lines), the
Tailwind primitives (`src/components/ui/*`), and the "goofy" Stage 1–2 layer (`src/styles/brand.css`, 1,253 lines)
that overrides parts of the other two, often with `!important`.

| # | Clash | Evidence | Where to see it |
|---|---|---|---|
| C-1 | **Three card looks.** Sticker cards (2.5 px ink outline + hard shadow) on home; glass cards (1 px line, soft blur shadow) on service page, related services, "Build your order", `Card`; gradient monogram tiles on game pages. | `brand.css` forces the sticker look on `.hot-card, .game, .v-card …` with `!important`; `Card.tsx` = `border-line bg-glass shadow-1`; `.svc` in `30-storefront.css` | `home-1440`, `service-1440`, `game-1440` |
| C-2 | **Borders disagree.** 145 rules use `1px solid var(--line)`; the new layer uses `2.5px solid var(--ink)`. | grep of `src/styles` | every page |
| C-3 | **Shadows disagree.** Soft blur shadows and coloured glows (`--sh-1`, `--sh-2`, `--glow`, 14 one-off glows) next to hard offset sticker shadows (`5px 5px 0 var(--ink)`). | `10-base`, `30-storefront`, `40-hub-art` vs `brand.css` | `service-1440` sidebar vs home cards |
| C-4 | **25 different corner radii** (3, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22 px, `99px`, `999px`, `50%`, tokens…). | grep of `border-radius` | — |
| C-5 | **Tabs have four active colours**: gold (menu panel), purple brand fill (login "Sign in / Create account"), 30 % accent mix (`Tabs.tsx`), translucent purple (`.roles-tabs`). | `brand.css` `.site-menu .k-tabs`, `Tabs.tsx`, `60-v8.css` | `login-390`, `design-1440` |
| C-6 | **Four chip styles**: `Chip` (`k-chip`), `.chip`, `.tag-chips button`, `.ver-switch a`. | `Chip.tsx`, `60-v8.css` | game page filters |
| C-7 | **Old purple is still hard-coded** 43 times (`rgba(168,85,255,…)`, `#a855ff`, `#b26bff`) plus the old v8 base colours `#0a0713`, `#12081f`, `rgba(7,5,15,…)`. | 6 legacy files | focus rings, roles tabs, hub, chat |
| C-8 | **Brand colour contrast risk.** The default brand colour `--site #a855ff` carries white text (`--on-site: #fff`) at **3.88:1**, under 4.5:1 for normal text. Live it may be different (Site settings set it at runtime), but the default must pass. | `tokens.css` | login tabs |
| C-9 | **Heading voices disagree.** Lilita One on `h1` and section titles, but an all-caps tracked heading ("OPTIMIZE YOUR TIME WITH GAMER'S HOUSE") and the old `--disp` 700 style in legacy rules (68 uses of `--disp`). The `/design` page still said "Display · Rajdhani". | `brand.css`, legacy CSS, old `DesignPage.tsx` | `home-1440` |
| C-10 | **Two logos.** The new house mark in the header, an old purple raster "GAMER'S HOUSE STORE" badge in the footer. | footer emblem URL is set in admin (Site settings), not in code | footer on every page |
| C-11 | **Page background has a hard edge.** The background glow stops in a straight line part-way down the service page. | `.hero-stage` / page art | `service-1440` at about 870 px |
| C-12 | **Spacing has no rhythm.** Service page sections are separated by very large empty gaps; the art placeholder is a huge empty box with two letters. | `80-product.css` | `service-1440` |
| C-13 | **(FIXED Stage 4)** **Game page is a wall** on phones: 25,500 px tall at 390 px, every service a full card, no category rail. Structure fix in Stage 4. | `game-390` | `game-390` |
| C-14 | **Override war.** 41 `!important` across the CSS; `brand.css` restyles legacy class names instead of the components owning their look. | grep | — |
| C-15 | **(FIXED Stage 6)** **Login card touches the header** on phones (no top space). | `login-390` | `login-390` |

### Content conflicts found during the audit (owner fixes in admin, not code)

| # | Issue | Fix |
|---|---|---|
| K-1 | The home "Why us" card **"Safe and transparent"** says *"Pay before or after, your choice."* on the live site. This breaks the pay-first rule (2026-12-10). The text comes from the database (homepage content), not from code. | Admin → Homepage → edit that card, e.g. *"Pay first, then chat with your booster inside the order and follow every step."* |
| K-2 | The footer shows the old purple raster emblem. | Admin → Site settings → footer emblem: remove it or upload the new house mark. Stage 2 will draw the house mark in the footer when no emblem is set. |
| K-3 | The `/design` page showed a live **countdown** with an invented end time. | Removed from the board. `Countdown` stays only for real promo end dates set in admin. |

## 3. The system (tokens)

All values live in `src/styles/tokens.css`. Stage 1 **adds** the Arcade House names next to the old ones without
changing old values, so no page moves until it is switched over in its own stage. Tailwind names are in brackets.

### Colour (contrast measured on the panel colour `#171a29` unless named)

| Role | Token | Value | Use and contrast |
|---|---|---|---|
| Player 1 · Boosting | `--p1` (`bg-p1`) | `#7a4bc8` | fills; white text 5.73:1 |
| | `--p1-deep` | `#5b2ba0` | pressed, gradient end; white 9.14:1 |
| | `--p1-hi` | `#b79bf3` | violet text and lines on dark, 7.40:1 |
| Player 2 · Market | `--p2` (`bg-p2`) | `#3a6cc4` | fills; white text 5.09:1 |
| | `--p2-deep` | `#2a57a8` | white 6.94:1 |
| | `--p2-hi` | `#8fb0f5` | blue text and lines on dark, 7.97:1 |
| Main action | `--cta` (`bg-cta`) | `#ffd23f` gold | the **one** most important button per screen; ink text 13.44:1 |
| Secondary | `--slate` | `#232836` | secondary buttons; text 12.48:1 |
| Neon cyan | `--neon-cyan` (`text-cyan`) | `#2ee6ff` | focus rings, NEW, bezels; 11.41:1; ink text on it |
| Neon magenta | `--neon-magenta` (`text-magenta`) | `#ff3d9a` | HOT, SALE; 5.25:1; **ink text on it, never white (3.29:1)** |
| Surfaces | `--surface-0/1/2/3` | `#0b0d14` / `#171a29` / `#22263a` / `#232836` | page / cards / inputs / slate |
| Text | `--text-1/2/3` | `#edebf7` / `#b9bdd0` / `#9fa4bd` | 14.66 / 9.25 / 7.00 :1 |
| Outline | `--ink` | `#0b0d14` | sticker outlines, hard shadows |
| Status | `--ok`, `--s-pending`, `--s-progress`, `--danger` | unchanged | |

Neon colours are for outlines and small moments only, never large areas.

### Type

| Face | Token | Use |
|---|---|---|
| Lilita One | `--title` | page titles, section titles, prices, the wordmark (one weight, never faux-bold) |
| Fredoka 500–700 | `--ui` | buttons, labels, card titles, leads |
| DM Sans 400–700 | `--body` | body text, descriptions, FAQ answers |
| Silkscreen (pixel) | `--pixel` | **tiny labels only**: P1, P2, HOT, NEW, LV, SOON, scoreboard prices. Never body text or buttons. Loaded with `next/font`, `preload: false`, so a page only downloads it when it shows a pixel label |

Scale: `--fs-pixel` 11 px · `--fs-xs` 12 · `sm` 14 · `md` 16 · `lg` 18 · `xl` 22 · `2xl` 28 · `3xl` 36 ·
`4xl` clamp 38–58 · `5xl` clamp 45–76 (hero words). **Speed stripes** (`.ah-stripes`) go on one or two big display
words per page only.

### Shape, depth, texture, motion

- Outline `--bw` 2.5 px ink (`--bw-sm` 2 px for inputs and chips). Radii: tags 6 · fields 14 · cards 20 · buttons,
  tabs and chips pill.
- Shadows are hard and offset, never blurred: `--sh-key` (buttons), `--sh-sticker-sm` (panels), `--sh-sticker`
  (cards), `--sh-sticker-lg` (hover, hero). Cabinet bezel: `--bezel-cyan / -p1 / -p2 / -magenta`.
- Screen texture `.ah-screen`: scanlines + dot grid at 2.5–2.8 % opacity, hero areas only.
- Motion: `--ease-bounce`, `--ease-squash`; squash on button press, wobble on sticker hover, coin pop on add to cart,
  a "Press start" blink that stops after 4 blinks (WCAG 2.2.2). Everything stops under `prefers-reduced-motion`.

## 4. Components (one of each)

Defined in `src/styles/arcade.css` (`ah-` classes) and shown on `/design`.

| Component | Class | Notes |
|---|---|---|
| Button | `.ah-btn` + `is-cta` / `is-p1` / `is-p2` / `is-soon` / `is-sm` / `is-lg` | min 48 px (44 px small); cyan focus ring; squash press. `is-soon` = honest "Coming soon", not a greyed-out broken button |
| Cabinet card | `.ah-cab` + `is-p1` / `is-p2` / `is-hot`, `.ah-cab-top`, `.ah-cab-foot` | games, services, offers |
| Panel | `.ah-panel` | forms, long text, staff screens (calmer) |
| Pixel tag | `.ah-px` + `is-hot` / `is-new` / `is-p1` / `is-p2` / `is-lv` | replaces `Badge` |
| Scoreboard | `.ah-score` | real numbers only |
| Diamond emblem | `.ah-diamond` + `is-p2` / `is-gold` / `is-cyan` / `is-lg`, `.ah-sec-head` | section headers, game monograms |
| Tabs | `.ah-tabs` (+ `is-p1` / `is-p2`) and `.ah-tab[aria-selected]` | one look; active = white sticker, or the world colour inside a world |
| Chip | `.ah-chip[aria-pressed]` | filters and options; replaces the four chip styles |
| Field | `.ah-field`, `.ah-input` | |
| Mode split | `.ah-mode`, `.ah-mode-side`, `.ah-mode-house` | stays two columns even at 390 px so left/right reads at a glance |
| Motion | `.ah-wobble`, `.ah-coin.is-pop`, `.ah-blink` | |

## 5. Rules

- Gold is used once per screen, for the main action. Everything else is slate or a world colour.
- Violet means boosting and blue means market, everywhere. Neutral things are neither.
- Arcade words are welcome ("Select your mode", "Player 1: Boosting"), but the real action is always written plainly
  next to them ("Pay now").
- Payment comes before the service. No invented numbers, reviews, viewers, countdowns or live activity. No seller
  flows: the house sells and prices everything.
- All art is drawn here (SVG/CSS) or is the house mark. No real game or console logos, characters or controllers.
- Logical CSS properties only (`inline-start`, `block-end`) so right-to-left works.

## 6. Plan for the next stages

| Stage | What moves to Arcade House |
|---|---|
| 2 Shell (done 2026-12-11) | shared components and the shell, see §7 |
| 3 Home | split "Select your mode" hero, then the existing sections (keys in `HOME_SECTIONS` unchanged) |
| 4 Boosting | new `/boosting/` hub; game pages with a category rail; service page option builder and sticky summary |
| 5 Marketplace | new `/marketplace/` (Coming soon while `features.marketplace` is false) |
| 6 Everything else | cart, checkout, track, account, auth, profiles, help, staff screens |
| 7 Polish | motion, empty/loading states, 404, performance and accessibility pass; delete legacy rules that nothing uses |

Each stage removes the legacy and `brand.css` rules it replaces, after checking nothing else uses them.

## 7. Stage log

### Stage 2: shell (2026-12-11, branch `design/stage-2-shell`)

**Shared components now render Arcade House** (so every page picks it up):
- `Button` / `btn()` → `.ah-btn` (primary = gold, ghost = slate, new `p1` / `p2`; danger and warn outlined).
  Small buttons are now 44 px tall (tap targets). The hook classes `btn primary ghost sm big` stay for context rules.
- `Card` → `.ah-panel`; prices (`PriceBox`) in Lilita gold. `Badge` → pixel tags (`.ah-px`).
  `Tabs` / `TabBar` → `.ah-tabs`. `Chip` → `.ah-chip`. `EmptyState` → dashed Lilita panel.
- `Dialog` frame → `.ah-sheet`; `Drawer` → `.ah-drawer`; every × close button (`.x`) → the 44 px round key `.ah-x`.
- Fields: every input, select and textarea gets a 2 px line, 14 px radius, 44 px height and a cyan focus ring.
- Focus ring everywhere: 3 px neon cyan. `--on-site` now follows the runtime contrast pick (default ink, 5:1): fixes C-8.
- Arcade component rules live in `@layer components`, so utility classes passed to a component and the carried-over
  context rules still win, exactly as with the old Tailwind-only components.

**Shell** (new `src/styles/shell.css`; the shell rules left `brand.css`):
- Header: slate sticker keys; the cart count is a gold pixel coin that pops when something is added (CSS on the
  existing `bump` class, no new JavaScript); wordmark in P1 / P2 light; popovers (search, account, games) are stickers.
- Side tabs: P1 BOOSTING / P2 MARKET with pixel tags and a neon inner line; shown from 1300 px (was 1380).
- Menu panel: "Select your mode" cards (P1 Boosting, P2 Market · Coming soon) on top; tabs use the shared look.
- Footer: a P1 | P2 stripe on top, Lilita brand name, caps column labels; the house mark (still) when Site settings
  has no footer emblem.
- Chat button: P1 → P2 bubble; unread dot in magenta with ink text.
- Cart drawer: cabinet card per game, Lilita gold prices, 44 px + / − keys.
- Cookie bar: sticker panel. Drawers slide in without fading, so text has full contrast from the first frame.

**Audit items:** C-5 (tabs) and C-8 (brand on-colour) resolved. C-10 partly: the house mark shows when no emblem is
set; the live emblem is admin content (CNT-2). C-1, C-2, C-3, C-6 partly: the shared components are unified; the
page-specific legacy rules (`.svc`, `.chip`, `.tag-chips`, `.ver-switch`, …) move with their pages. C-15 is Stage 6.

**Staff screens** (checked 2026-12-11 signed in as an admin against live data, screenshots kept private): 15 screens at 1440, 768 and 390 px, no serious or critical axe problems. Fixed in the shell: the header avatar sat in a box (`.acct` name clash) and the "Editing mode" bar used the old purple. Still old: "Board / List", "Active / Archive / All" toggles and the Team & roles tabs (Stage 6). Before this check: staff screens need a signed-in staff session, which
the local static build can't make without the test database. They use the same `Button`, `Tabs` and `Dialog`, so they
changed too: run `npx playwright test tests/a11y/staff.spec.ts` with the test database before merging.

### Stage 3: simple home + hub pages (2026-12-11, branch `design/stage-3-home`, pushed to `main` at the owner's request)

The owner asked for a simpler home, separate Boosting and Marketplace pages, and the full game list on its own page.

- **Home** (`/`): headline, "Select your mode" split (P1 Boosting → `/boosting/`, P2 Marketplace → `/marketplace/`,
  house mark in the middle), trust ticks, a two-step quick order (game → service → price → Add to cart), four
  "Popular right now" cabinet cards, How it works, Reviews, FAQ and a new help strip (chat, Discord, track). The rating
  pill, rotating game art and "What are you after?" tiles are gone.
- **Boosting** (`/boosting/`): P1 banner, then popular games, top services, runs, why-us, numbers, guarantee, VIP
  rewards, teams and boosters, contact + custom request (`#contact`), recruitment.
- **All games** (`/games/`): banner, the searchable game grid, the games ticker.
- **Marketplace** (`/marketplace/`): honest "Coming soon" page (what it will sell, how it will work). No listings, no prices.
- `HOME_SECTIONS` keys unchanged; one key appended (`help`). `MOVED` in `src/features/homepage/lib/sections.ts` says
  which page a section shows on; Arrange homepage still switches each one on/off and orders it. Old anchors
  (`/#games`, `/#contact`, `/#rewards`, …) redirect to the new pages; `#faq`, `#how`, `#reviews` stay on home.
- New routes `routes.games()`, `routes.boosting(id?)`, `routes.marketplace()`; header side tabs, menu, footer, search,
  cart, account and game page link to them. Sitemap lists the three pages. Styles in `src/styles/pages.css`.
- Checks: typecheck, lint, 132 unit tests, build + check-build pass; axe (wcag2a/aa, 2.1aa) 0 serious/critical on
  `/`, `/boosting/`, `/games/`, `/marketplace/` at desktop and Pixel 7. Screenshots in `docs/design/shots/stage-3/`.
- Left for later: delete dead home CSS in `brand.css` (`hero-v2`, `.was`, `.h1-punch`, `HeroStage` styles).

### Stage 4: Boosting world, game and service pages (2026-12-11, branch `design/stage-4-boosting`)

- **Game page** (fixes C-13): service cards are P1 cabinet cards (ink outline, violet bezel, magenta bezel when hot,
  gold ring when in the cart). The two-letter placeholder strip is gone; the picture strip only shows when the admin
  set an icon. On phones the price and button sit beside the title, at most two "includes" lines show, featured deals
  show the top three, and the filter bar no longer sticks over a quarter of the screen. Category tabs use the shared
  key look (P1 when on); category headings get a small P1 diamond.
  Height: 26,104 → 14,608 px at 390; 11,830 → 8,856 px at 1440.
- **Service page**: no empty placeholder picture; game and category tags above the title; the 68 px legacy
  `section` padding no longer applies to `.sp-sec` (it caused the big gaps). Build box is a cabinet with a P1 title
  bar and gold total; option buttons turn P1 when picked. Height at 1440: 3,118 → ~2,030 px.
- Styles in `src/styles/boosting.css`. Markup changes only in `ServiceList.tsx` (`ServiceCard`) and `ServicePage.tsx`;
  data attributes, buttons and cart/pricing calls unchanged.
- Checks: typecheck, lint, 132 unit tests, build pass; axe 0 serious/critical on `/game/aion-2/`, a service page,
  `/boosting/`, `/game/world-of-warcraft/` at desktop and Pixel 7. Shots in `docs/design/shots/stage-4/`
  (before: `stage-2/game-*`, `stage-2/service-*`).

### Stage 6: every other page (2026-12-11, branch `design/stage-6-rest`)

CSS only (`src/styles/rest.css`), plus checkout/team/pages states in `tools/design-shots.mjs`. No component logic changed.

- **One segmented toggle** (`.seg`): staff Board/List, Active/Archive/All, Team & roles tabs and the Sign in /
  Create account switch all use the shared key look (P1 when on). Removes the last old purple toggles (TD-10 note).
- **Dialogs and forms** (`.dlg-form`): the old purple gradient is gone; plain panel on its own page, no second frame
  inside a dialog. Checkout total and every `.o-total` are gold; step progress is cyan for the current step.
- **Sign in / Create account**: room under the header on phones (C-15 fixed), 520 px card with P1 bezel.
- **Track**: title font instead of the all-caps heading, the form sits in a cabinet panel.
- **Empty, signed-out and 404 pages** (`.page-nf`): one dashed panel. **Short pages** keep the footer at the bottom.
- **Team and booster profiles**: stat tiles are sticker panels with pixel labels; the 68 px legacy section padding
  no longer applies to `.tr-sec`.
- Checks: lint, 132 unit tests, build pass; axe 0 serious/critical on `/login/`, `/signup/`, `/track/`, `/account/`,
  `/team/gamers-house/`, `/pages/`, the 404 page and the checkout dialog, at desktop and Pixel 7.
  Shots: before `docs/design/shots/stage-6-before/` (and `stage-2/`), after `docs/design/shots/stage-6/`.
- Not checked signed in: the staff screens (needs a staff session). The `.seg` change is CSS only; check Board/List,
  Active/Archive/All and Team & roles once signed in.

### Stage 7: polish (2026-12-11, branch `design/stage-7-polish`)

- **Dead CSS removed**: 133 selectors (about 8 KB) for things no component renders any more: the old home hero
  (`hero-v2`, `hero-stage`, `hs-*`, `h1-punch`, "What are you after?" tiles, old popular row, 3-tap picker "needs"),
  old nav/step bars, old design-page swatches, `foot-modes`, `sm-soon` and others. Found with a script that lists CSS
  classes no `.ts/.tsx` file names; pruned with postcss so everything else stays byte for byte. Kept: classes built
  at runtime (`st-${status}`, `p-${payment}`, `pst-${status}`, `role-${role}`).
- **Bundle budget** (public JS ≤ ~366 KB gzip): home was 367.1 KB because home, Boosting and All games shared one
  module that imported every section. Split into `HomePage.tsx`, `BoostingPage.tsx`, `GamesPage.tsx` with a shared
  `hub.tsx`; the runs schedule (off by default) on Boosting is its own chunk. Now: home 363.2, Boosting 365.0,
  game 362.6, service 360.4, track 359.6 KB gzip.
- **Loading states**: every `aria-busy` panel/page shows one arcade "Loading" (a bouncing gold pixel block + pixel
  label) instead of an empty box; stops under reduced motion like all motion.
- Checks: lint, 132 unit tests, build pass; axe 0 serious/critical on 12 pages (home, Boosting, All games,
  Marketplace, game, service, track, login, account, team, 404, design) at desktop and Pixel 7.
  Final screenshot set: `docs/design/shots/stage-7/`.
- Still open: staff screens to be checked signed in; content items CNT-1 ("Pay before or after" text on the
  Boosting page's "Safe and transparent" card) and CNT-2 (old raster footer emblem) are admin content.

### Stage 8: owner feedback (2026-12-11, branch `design/stage-8-feedback`)

- **Home**: Quick order removed. "Popular right now" moved to All games, under a Boosting / Marketplace (soon) switch
  so the client picks a side first. "Why us" cards and House Guarantee moved back to Home (`MOVED` in
  `homepage/lib/sections.ts`; keys unchanged). The middle house (`PlayMark`) follows the pointer with its eyes, makes
  an "O" face while Boosting or Marketplace is hovered or focused, and on click rolls to the left wall and bounces
  back (`hh-roll`); no motion under reduced motion.
- **Boosting**: new hero (`sections/BoostHero.tsx`) with the top game's art, "Popular offers" by category tabs, and a
  three-step "How it works" (Pick your boost / Pay first / We play, you track). "Choose a team" and "Our boosters"
  are no longer shown to clients (section `teams` is staff-only; staff see people in Members).
- **Marketplace**: G2G-style shell: game picker, category chips (Accounts, Coins, Items, Top-ups), filters and sort
  (disabled until offers exist), an honest "No offers yet" result and "How it will work". No listings, no fake data.
- **Members** (was "Team & roles"): `/roles/` tab and every menu link renamed. Search plus filters Everyone / Clients /
  Boosters / Admins & support / Sellers. Each row opens a details dialog: the person's facts, orders placed (with the
  booster who did each), jobs done as a booster, and the existing role / suspend / owner actions. Sellers is empty
  until the seller system exists. Uses the existing `admin_users` RPC and staff order list; no new queries.
- **Support chat**: help-center front with Home / Help / Messages tabs (`chat/widget/HelpDesk.tsx`). Home: greeting,
  "Talk to a live agent", search, topics Boosting / Marketplace / My orders, each with short answers and links. Help:
  searchable answers plus the site FAQ. Messages: the unchanged private conversation; "Live agent" uses the existing
  human handoff, so it lands in the Support inbox. Chat logic and RPCs untouched.
- Checks: lint, typecheck, 132 unit tests, build pass; axe 0 serious/critical on home, Boosting, All games,
  Marketplace (desktop and Pixel 7) and on every chat screen. Bundle: home 361.1, Boosting 363.7, game 361.2,
  service 359.0, track 358.2 KB gzip. Screenshots: `docs/design/shots/stage-8/`.
- **Not built (needs the database, separate project)**: sellers listing their own offers and prices on the
  marketplace (seller role, listings, admin-managed games and categories); categories unified across all games for
  boosting (catalog restructure). Booster pay stays out of prices: boosters work under agreements with the owners.
