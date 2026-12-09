// Every editable thing and its fields (legacy schema.js, unchanged). Admin forms are generated from this,
// so adding a field is one line. Types: text | textarea | tags | lines | image | media | icon | color | select | bool
export type FieldType =
  "text" | "textarea" | "tags" | "lines" | "image" | "media" | "icon" | "color" | "select" | "bool";
export type Field = {
  k: string;
  label: string;
  type: FieldType;
  req?: boolean;
  rows?: number;
  options?: string[];
  dflt?: string;
  list?: string;
};
export type KindSchema = { label: string; single?: boolean; fields: Field[] };
export type EditKind = "site" | "game" | "category" | "service" | "team" | "member" | "review" | "page" | "faq";
export const SCHEMA: Record<EditKind, KindSchema> = {
  site: {
    label: "Site settings",
    single: true,
    fields: [
      { k: "brand", label: "Team name", type: "text", req: true },
      { k: "logo", label: "Logo shown in the top bar (optional)", type: "image" },
      { k: "emblem", label: "Large logo for the footer and sign-in (optional)", type: "image" },
      { k: "favicon", label: "Website icon (the small icon in the browser tab)", type: "image" },
      { k: "status", label: "Status badge, e.g. Taking orders now", type: "text" },
      { k: "headline", label: "Main headline", type: "text" },
      { k: "subheadline", label: "Text under the headline", type: "textarea", rows: 3 },
      { k: "accent", label: "Brand colour", type: "color" },
      { k: "accent2", label: "Second colour for HOT, sale and discount labels", type: "color", dflt: "#ff4fa3" },
      {
        k: "hero_media",
        label:
          "Moving background for the top of the home page: a GIF, MP4 or WebM (optional; the game artwork carousel is used if empty)",
        type: "media",
      },
      { k: "talk_media", label: "Picture, GIF or video behind “Talk to us” (optional)", type: "media" },
      { k: "discord", label: "Discord invite link (public)", type: "text" },
      { k: "email", label: "Public contact email (optional)", type: "text" },
      { k: "stats", label: "Numbers strip. One per line: value | label (leave empty to hide)", type: "lines", rows: 3 },
      { k: "features", label: "Why choose us. One per line: Title | text", type: "lines", rows: 5 },
      { k: "steps", label: "How it works. One per line: Title | text", type: "lines", rows: 5 },
      {
        k: "promo",
        label: "Banner above the menu, e.g. Winter sale: use code WINTER10 (leave empty to hide)",
        type: "text",
      },
      { k: "promo_link", label: "Banner link (optional)", type: "text" },
      {
        k: "promo_codes",
        label:
          "Codes in the banner, one per line: CODE | what it gives (visitors can copy them), e.g. WINTER10 | 10% off",
        type: "lines",
        rows: 2,
      },
      {
        k: "promo_ends",
        label: "Banner countdown ends at, e.g. 2026-12-31 23:59 (your local time; leave empty for no countdown)",
        type: "text",
      },
      { k: "trust_ticks", label: "Three trust ticks under the headline, one per line", type: "lines", rows: 3 },
      { k: "protection_title", label: "Buyer protection title, e.g. House Guarantee", type: "text" },
      { k: "protection_text", label: "Buyer protection intro", type: "textarea", rows: 2 },
      { k: "protection", label: "Buyer protection promises, one per line: Title | text", type: "lines", rows: 4 },
      { k: "rating", label: "Rating shown in the hero, e.g. 4.9 (leave empty to hide)", type: "text" },
      { k: "rating_count", label: "Number of reviews, e.g. 1,200 (optional)", type: "text" },
      { k: "values", label: "Three promise cards. One per line: Title | text", type: "lines", rows: 4 },
      {
        k: "rewards",
        label: "Rewards ladder. One per line: spend in $ | reward (e.g. 50 | 5% off, code THANKS5)",
        type: "lines",
        rows: 5,
      },
      {
        k: "recruit_title",
        label: "Booster recruitment title, e.g. Monetize your skills (leave empty to hide)",
        type: "text",
      },
      {
        k: "recruit_skills",
        label: "Skills ticker under the recruitment title. One per line, e.g. Communication skills",
        type: "lines",
        rows: 4,
      },
      { k: "recruit_text", label: "Booster recruitment text and requirements", type: "textarea", rows: 4 },
      { k: "more_games", label: "Text on the “more games” tile", type: "text" },
      { k: "disclaimer", label: "Footer disclaimer", type: "textarea", rows: 2 },
      {
        k: "cookie_text",
        label: "Cookie banner text (leave empty for the default; the banner links to your Cookies page)",
        type: "textarea",
        rows: 2,
      },
      {
        k: "legal_links",
        label: "Footer legal links, one per line: Label | link (e.g. Terms | https://…)",
        type: "lines",
        rows: 4,
      },
      { k: "socials", label: "Footer social links, one per line: Label | link", type: "lines", rows: 3 },
      {
        k: "payment_methods",
        label: "Payment methods shown in the footer and at checkout, one per line (text, e.g. PayPal)",
        type: "lines",
        rows: 3,
      },
      {
        k: "payment_note",
        label:
          "Checkout payment note, e.g. We confirm the payment details with you on Discord. Nothing is charged on this website.",
        type: "textarea",
        rows: 2,
      },
      {
        k: "mode_tip",
        label: "Selfplay / Piloted explanation (tooltip on the service page)",
        type: "textarea",
        rows: 3,
      },
      {
        k: "points_rate",
        label: "Reward points per $1 spent, shown as “You earn N points” (leave empty to hide)",
        type: "text",
      },
      { k: "runs_title", label: "Title of the runs schedule, e.g. Upcoming raids", type: "text" },
      { k: "runs_text", label: "Text under the runs schedule title (optional)", type: "text" },
      {
        k: "currencies",
        label:
          "Extra currencies for showing prices, one per line: CODE | rate for 1 USD | symbol (e.g. EUR | 0.92 | €). Orders are always charged in USD.",
        type: "lines",
        rows: 3,
      },
    ],
  },
  game: {
    label: "Game",
    fields: [
      { k: "name", label: "Game name", type: "text", req: true },
      { k: "icon", label: "Game icon (an emoji like 🎮, or upload / paste an image)", type: "icon" },
      { k: "status", label: "Status", type: "select", options: ["Live", "Coming soon"] },
      { k: "tagline", label: "Short tagline (shown on the game card)", type: "text" },
      { k: "badge", label: "Corner badge on the game card, e.g. new, hot, updated (optional)", type: "text" },
      { k: "description", label: "Description (shown on the game page)", type: "textarea", rows: 4 },
      {
        k: "group",
        label:
          "Version group, e.g. World of Warcraft. Games with the same group share one card on the home page and get a version switcher (optional)",
        type: "text",
      },
      {
        k: "run_types",
        label:
          "Run types customers can filter by, comma separated, e.g. Full Clear, High Speed Run (tag services with the same words)",
        type: "tags",
      },
      { k: "notice", label: "Important notice above the price list (optional)", type: "textarea", rows: 3 },
      { k: "priority", label: "Order in “Popular” lists (1 = first, empty = by popularity)", type: "text" },
      {
        k: "seo_text",
        label:
          "Long description at the bottom of the game page (good for Google). Leave an empty line between paragraphs.",
        type: "textarea",
        rows: 6,
      },
      { k: "faq", label: "Questions for this game, one per line: Question | Answer", type: "lines", rows: 4 },
      { k: "contact", label: "Direct contact for this game, e.g. Discord name (optional)", type: "text" },
      { k: "accent", label: "Game colour", type: "color" },
      {
        k: "cover",
        label: "Cover image for the game card (optional, animated artwork is generated if empty)",
        type: "image",
      },
      {
        k: "banner",
        label: "Wide banner for the top of the game page: a picture, GIF, MP4 or WebM (optional)",
        type: "media",
      },
      {
        k: "art",
        label: "Generated artwork style (used when no image is uploaded)",
        type: "select",
        options: ["Auto", "Fantasy realm", "Arena", "Frontier", "Cyber city", "Cosmos"],
      },
      {
        k: "split_mode",
        label: "Boosters payout for this game",
        type: "select",
        options: ["Equal seats x runs done (MMO runs)", "By work done (hours, levels)", "Typed amounts"],
      },
      {
        k: "split_leftover",
        label: "Runs nobody finished",
        type: "select",
        options: ["Shared by who did 100%", "Pro rata, by work done", "Team keeps it"],
      },
      { k: "split_seats", label: "Boosters per run (0 = however many worked)", type: "text" },
    ],
  },
  category: {
    label: "Category",
    fields: [
      { k: "name", label: "Category name", type: "text", req: true },
      { k: "icon", label: "Category icon (emoji, or upload / paste an image)", type: "icon" },
      { k: "badge", label: "Corner badge on the category tab, e.g. hot or new (optional)", type: "text" },
      { k: "description", label: "Short description (optional)", type: "text" },
    ],
  },
  service: {
    label: "Service",
    fields: [
      { k: "category", label: "Category (pick one, or type a new name)", type: "text", req: true, list: "category" },
      { k: "title", label: "Service", type: "text", req: true },
      { k: "icon", label: "Service icon (optional: emoji, or upload / paste an image)", type: "icon" },
      { k: "summary", label: "Short description, 1–2 lines (shown on the service card)", type: "textarea", rows: 2 },
      { k: "price", label: "Price in USD (leave empty or write Quote for a custom quote)", type: "text" },
      { k: "unit", label: "Price unit, e.g. / hour (optional)", type: "text" },
      { k: "eta", label: "ETA, e.g. 1-2 days (optional)", type: "text" },
      { k: "includes", label: "What you get (one per line, optional)", type: "lines", rows: 5 },
      { k: "notes", label: "Notes (short, shown on the card, optional)", type: "textarea", rows: 3 },
      {
        k: "options",
        label:
          "Options with live price. One group per line: Group: First choice | Choice +15 | Choice +20% | Choice x1.5 (the first choice is the default). From → to choices: Levels: range 1-60 step 1 @ 2 | 40-60 @ 3 (price per step; a bracket “A-B @ price” overrides it). Add-ons the client can tick (any number): start the line with + , e.g. +Extras: Stream +10 | Priority +20%",
        type: "lines",
        rows: 4,
      },
      {
        k: "description",
        label: "Service page: full description (blank line = new paragraph, optional)",
        type: "textarea",
        rows: 5,
      },
      {
        k: "requirements",
        label: "Service page: requirements, one per line (e.g. Level 80 character)",
        type: "lines",
        rows: 3,
      },
      { k: "faq", label: "Service page: questions, one per line: Question | Answer", type: "lines", rows: 3 },
      {
        k: "gallery",
        label: "Service page: pictures or short videos, one link per line (first = main)",
        type: "lines",
        rows: 3,
      },
      {
        k: "tags",
        label: "Tags, comma separated, e.g. run types: Full Clear, High Speed Run (optional)",
        type: "tags",
      },
      { k: "badge", label: "Badge, e.g. Save $15 (optional)", type: "text" },
      { k: "hot", label: "Mark as popular", type: "bool" },
      {
        k: "quick",
        label: "Quick start (starts within 30 minutes; also shown automatically when the ETA is 30 min or less)",
        type: "bool",
      },
    ],
  },
  team: {
    label: "Team",
    fields: [
      { k: "name", label: "Team name", type: "text", req: true },
      { k: "logo", label: "Team logo (emoji, or upload / paste an image)", type: "icon" },
      { k: "tagline", label: "One-line pitch (shown on the team card)", type: "text" },
      { k: "description", label: "About the team (shown on the team page)", type: "textarea", rows: 4 },
      {
        k: "games",
        label: "Games this team plays (comma separated, use the game names. Leave empty = all games)",
        type: "tags",
      },
      { k: "discord_invite", label: "Team Discord invite link (optional, must start with https://)", type: "text" },
      { k: "listed", label: "Show this team to clients (untick to hide it)", type: "bool" },
    ],
  },
  member: {
    label: "Booster",
    fields: [
      { k: "name", label: "Name", type: "text", req: true },
      { k: "role", label: "Role, e.g. Aion 2 booster", type: "text" },
      { k: "games", label: "Games (comma separated)", type: "tags" },
      { k: "bio", label: "Short bio", type: "textarea", rows: 3 },
      { k: "discord", label: "Discord name (optional)", type: "text" },
      { k: "avatar", label: "Photo (optional)", type: "image" },
    ],
  },
  review: {
    label: "Review",
    fields: [
      { k: "author", label: "Customer name", type: "text", req: true },
      { k: "game", label: "Game", type: "text" },
      { k: "service", label: "Service title (optional: shows this review on that service page)", type: "text" },
      { k: "rating", label: "Rating (1-5)", type: "text" },
      { k: "text", label: "Review", type: "textarea", rows: 4, req: true },
    ],
  },
  page: {
    label: "Page",
    fields: [
      { k: "title", label: "Page title", type: "text", req: true },
      {
        k: "slug",
        label: "Link name (letters, numbers, dashes). The page opens at #/page/<link name>",
        type: "text",
        req: true,
      },
      {
        k: "body",
        label:
          "Text. Write # Heading, ## Smaller heading, - list item, **bold**, *italic*, [link text](https://…). Leave an empty line between paragraphs.",
        type: "textarea",
        rows: 18,
      },
      { k: "footer", label: "Show a link to this page in the footer", type: "bool" },
    ],
  },
  faq: {
    label: "Question",
    fields: [
      { k: "question", label: "Question", type: "text", req: true },
      { k: "answer", label: "Answer", type: "textarea", rows: 4 },
    ],
  },
};
