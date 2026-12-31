// The one place that says who may open what (docs: ROLES_AND_ROUTING). Menus, the staff bar, tabs, buy buttons, the page
// guard (RoleGate) and the redirect after signing in all read it. Pure functions, unit tested.
// An account can hold several roles, so everything is worked out from capabilities (active permissions, teams, seller
// status), never from the stored role name. The site only hides things with this; the database checks everything again.
import { routes } from "./routes";

export type Me = {
  signed: boolean;
  /** is_platform_admin: the owner or an admin with full access */
  isPlatform: boolean;
  /** the role that works now (my_access().role): user | support | admin | owner */
  role?: string | null;
  owner?: boolean;
  /** the permissions that work now: empty while suspended or while the two-factor code is missing */
  activePerms: readonly string[];
  memberships: ReadonlyArray<{ role: string }>;
  /** the permissions the account has on paper; only used to explain why a page is closed */
  storedPerms?: readonly string[];
  suspended?: boolean;
  /** the owner's two-factor rule is on and this session has no code yet */
  mfaPending?: boolean;
  /** sellers.status, null for people who don't sell */
  seller?: string | null;
};

export const GUEST: Me = { signed: false, isPlatform: false, activePerms: [], memberships: [] };

// ── capabilities ──
const active = (me: Me) => me.signed && !me.suspended;
export const has = (me: Me, ...perms: string[]) =>
  active(me) && (me.isPlatform || perms.some((p) => me.activePerms.includes(p)));
export const isOwner = (me: Me) => active(me) && !!me.owner;
export const isPlatformAdmin = (me: Me) => active(me) && me.isPlatform;
/** owner or admin of a team: a team rank, not a site admin. Paused, like admin rights, until the two-factor code is in. */
export const isLeader = (me: Me) =>
  active(me) && !me.mfaPending && me.memberships.some((m) => m.role === "owner" || m.role === "admin");
/** Everybody in a team can take jobs (job_booster_check, 27_job_board.sql), so a leader who also plays keeps /jobs/. */
export const takesJobs = (me: Me) => active(me) && me.memberships.length > 0;
export const isSeller = (me: Me) => active(me) && me.seller === "active";
/** Loads the editors and staff dialogs. */
export const isStaff = (me: Me) => active(me) && (me.isPlatform || me.activePerms.length > 0 || isLeader(me));

/** May change the storefront: the item rules in the database want Catalog or Content, a team rank is not enough. */
export const canEditSite = (me: Me) => has(me, "catalog", "content");
/** save_run(): Catalog, or the leader of the run's team. */
export const canEditRuns = (me: Me) => has(me, "catalog") || isLeader(me);
/** Seller offers before the marketplace opens. */
export const canPreviewMarket = (me: Me) => has(me, "catalog", "users");
/** set_booster_profile_visible(): Teams, Users, or a leader of the booster's team. */
export const canHideBooster = (me: Me) => has(me, "teams", "users") || isLeader(me);

export const CANT_BUY = "Booster accounts can’t buy. To place an order, use a separate client account.";

/** Boosters don't buy (46_roles_money_and_permissions.sql). The owner and admins may still place a test order. */
export const canBuy = (me: Me): boolean =>
  !me.signed ||
  me.isPlatform ||
  !!me.owner ||
  ["owner", "admin"].includes(me.role ?? "") ||
  !me.memberships.some((m) => m.role === "booster");

/** The totals on the Orders desk (to collect, collected). Support sees the price of one order, never the totals. */
export const seesMoney = (me: Me) => has(me, "payments", "payouts", "reports");
/** Leads a team and has no order permission: gets the team's own list (team_orders, 48), without contacts or prices. */
export const onlyLeads = (me: Me) => isLeader(me) && !has(me, "orders", "routing", "payments", "payouts", "chat");
/** What each part of the Orders desk is for (section 5.1). The desk opens on the first one. */
export type Queue = "check" | "assign" | "unpaid" | "pay";
export const queuesOf = (me: Me): Queue[] => [
  ...(has(me, "orders") ? (["check", "assign"] as const) : []),
  ...(has(me, "payments") ? (["unpaid"] as const) : []),
  ...(has(me, "payouts") ? (["pay"] as const) : []),
];

/** Splits, finalizing and payout batches belong to the Payouts permission, not to a team role. */
export const canPayBoosters = (me: Me): boolean => has(me, "payouts");

// ── the access table ──
export type Workspace = "client" | "booster" | "seller" | "staff";
type Check = (me: Me) => boolean;
type Tab = { key: string; can: Check; who: string };
type Rule = {
  path: string;
  can: Check;
  /** "Go to …" on the button of somebody else's closed page */
  label: string;
  /** one sentence: who the page is for */
  who: string;
  ws?: Workspace;
  tabs?: Tab[];
};
const tab = (key: string, who: string, can: Check): Tab => ({ key, who, can });
const anyTab =
  (tabs: Tab[]): Check =>
  (me) =>
    tabs.some((t) => t.can(me));

const SUPPORT_TABS = [
  tab("inbox", "This page is for people who answer the support chat.", (me) => has(me, "chat")),
  tab("agent", "This page is for admins who set up the chat assistant.", (me) => has(me, "ai_agent")),
  tab("kb", "This page is for admins who set up the chat assistant.", (me) => has(me, "ai_agent")),
  tab("canned", "This page is for people who answer the support chat.", (me) => has(me, "chat")),
  tab("data", "This page is for people who answer the support chat.", (me) => has(me, "chat")),
];
const TRUST_TABS = [
  tab("reviews", "This page is for admins who look after reviews.", (me) => has(me, "content")),
  tab("disputes", "This page is for people who handle problem reports.", (me) => has(me, "orders", "payments", "chat")),
  tab("settings", "This page is for admins who look after reviews.", (me) => has(me, "content")),
  tab("payments", "This page is for admins who handle payments.", (me) => has(me, "payments")),
  tab("refunds", "This page is for admins who handle payments.", (me) => has(me, "payments")),
  tab("payouts", "This page is for admins who pay the boosters.", (me) => has(me, "payouts")),
  tab("ledger", "This page is for admins who handle payments or payouts.", (me) => has(me, "payments", "payouts")),
];
const ROLES_TABS = [
  tab("people", "This page is for admins who manage members.", (me) => has(me, "users")),
  tab("invites", "This page is for admins who manage members.", (me) => has(me, "users")),
  tab("verify", "This page is for admins who manage members.", (me) => has(me, "users")),
  tab("apps", "This page is for admins who manage teams.", (me) => has(me, "teams")),
  tab("market", "This page is for admins who run the marketplace.", (me) =>
    has(me, "users", "catalog", "payouts", "settings"),
  ),
  tab("jobs", "This page is for admins who set up jobs and shares.", (me) => has(me, "settings", "teams", "payouts")),
  tab("signin", "This page is for the owner.", isOwner),
  tab("audit", "The audit log is for the owner.", isOwner),
];

const signed: Check = (me) => me.signed;
/** Private pages. A page that is in neither list does not exist. */
const RULES: Rule[] = [
  { path: "/account/", label: "My orders", who: "Sign in to see your orders.", ws: "client", can: signed },
  { path: "/two-factor/", label: "Two-step sign-in", who: "Sign in first.", can: signed },
  { path: "/jobs/", label: "Jobs", who: "The job board is for approved boosters.", ws: "booster", can: takesJobs },
  { path: "/me/verify/", label: "Verify your identity", who: "Sign in first.", can: signed },
  { path: "/me/profile/", label: "My public profile", who: "Public profiles are for boosters.", can: takesJobs },
  {
    path: "/dashboard/",
    label: "the Orders desk",
    who: "The Orders desk is for team leaders, support and admins who handle orders.",
    ws: "staff",
    can: (me) => has(me, "orders", "routing", "payments", "payouts", "chat") || isLeader(me),
  },
  {
    path: "/hub/",
    label: "the Team hub",
    who: "The Team hub is for team leaders and admins who handle payouts or reports.",
    ws: "staff",
    can: (me) => has(me, "payouts", "reports") || isLeader(me),
  },
  {
    path: "/support/",
    label: "the Support inbox",
    who: "This page is for the support team.",
    ws: "staff",
    can: anyTab(SUPPORT_TABS),
    tabs: SUPPORT_TABS,
  },
  ...TRUST_TABS.map((t) => ({
    path: `/trust/${t.key}/`,
    label: { payments: "Payments", refunds: "Refunds", payouts: "the Payment list", ledger: "the Money ledger" }[t.key] ?? "Reviews & problem reports",
    who: t.who,
    ws: "staff" as const,
    can: t.can,
  })),
  {
    path: "/trust/",
    label: "Reviews & problem reports",
    who: "This page is for admins who handle reviews, problem reports or money.",
    ws: "staff",
    can: anyTab(TRUST_TABS),
  },
  {
    path: "/roles/",
    label: "Members",
    who: "This page is for admins who manage members, teams or settings.",
    ws: "staff",
    can: anyTab(ROLES_TABS),
    tabs: ROLES_TABS,
  },
  {
    path: "/admin/",
    label: "Admin",
    who: "This page is for the owner and admins with full access.",
    ws: "staff",
    can: isPlatformAdmin,
  },
  ...["import", "bulk"].map((p) => ({
    path: `/admin/catalog/${p}/`,
    label: "the catalog tools",
    who: "This page is for admins who edit the catalog.",
    ws: "staff" as const,
    can: (me: Me) => has(me, "catalog"),
  })),
  ...["/admin/homepage/", "/design/"].map((path) => ({
    path,
    label: path === "/design/" ? "the design system" : "Arrange homepage",
    who: "This page is for admins who edit the site’s content.",
    ws: "staff" as const,
    can: (me: Me) => has(me, "content"),
  })),
  {
    path: "/admin/spam/",
    label: "Spam protection",
    who: "This page is for admins who change the site settings.",
    ws: "staff",
    can: (me) => has(me, "settings"),
  },
];
const PUBLIC =
  /^\/(?:(?:boosting|games|marketplace|pages|offer|track|login|signup|reset|sell)\/|(?:game|service|team|booster|page)\/[^/]+\/)?$/;
const SIGN_IN = ["/login/", "/signup/", "/reset/"];

const split = (path: string) => {
  const u = new URL(path, "https://site.invalid");
  return { path: u.pathname.endsWith("/") ? u.pathname : `${u.pathname}/`, query: u.searchParams };
};
const ruleOf = (path: string): Rule | undefined =>
  RULES.find((r) => r.path === path) ??
  // /trust/pages/ and other old or unknown sections open the first allowed one
  (/^\/trust\/[^/]+\/$/.test(path) ? RULES.find((r) => r.path === "/trust/") : undefined);

export const isPublic = (path: string) => PUBLIC.test(split(path).path);

/** May this person open this address? Understands ?tab=. An address that is not in the table is closed. */
export function canOpen(path: string, me: Me): boolean {
  const p = split(path);
  if (PUBLIC.test(p.path)) return true;
  const r = ruleOf(p.path);
  if (!r) return false;
  const t = r.tabs?.find((x) => x.key === p.query.get("tab"));
  return (t ?? r).can(me);
}
/** One sentence that says who a private page is for. */
export function whoFor(path: string): string {
  const p = split(path);
  const r = ruleOf(p.path);
  return (r?.tabs?.find((x) => x.key === p.query.get("tab")) ?? r)?.who ?? "This page is not for your account.";
}
export const labelOf = (path: string) => (path === "/" ? "the store" : (ruleOf(split(path).path)?.label ?? "the page"));
export const workspaceOf = (path: string): Workspace | undefined => ruleOf(split(path).path)?.ws;

const TABS = { "/support/": SUPPORT_TABS, "/roles/": ROLES_TABS, "/trust/": TRUST_TABS };
/** The sections of a tabbed page this person may open, in order. */
export const tabsOf = (page: keyof typeof TABS, me: Me): string[] =>
  TABS[page].filter((t) => t.can(me)).map((t) => t.key);
export const isTab = (page: keyof typeof TABS, key: string) => TABS[page].some((t) => t.key === key);

/** Why is this page closed? The account would open it without the suspension, or with the two-factor code. */
export function closedBecause(path: string, me: Me): "signed-out" | "suspended" | "two-factor" | "role" {
  if (!me.signed) return "signed-out";
  if (me.suspended) return "suspended";
  if (me.mfaPending) {
    const full = { ...me, mfaPending: false, activePerms: me.storedPerms ?? [], owner: me.role === "owner" };
    if (canOpen(path, { ...full, isPlatform: full.owner || full.activePerms.length >= ALL_PERMS })) return "two-factor";
  }
  return "role";
}
/** perm_list() in 10_roles.sql; an admin with all of them is a full admin. */
const ALL_PERMS = 13;

// ── where people land ──
const STAFF_PAGES = [
  "/dashboard/",
  "/hub/",
  "/support/",
  "/trust/reviews/",
  "/trust/disputes/",
  "/trust/payments/",
  "/trust/payouts/",
  "/trust/ledger/",
  "/roles/",
  "/admin/catalog/import/",
  "/admin/homepage/",
  "/admin/spam/",
];
function staffHome(me: Me): string | undefined {
  if (isPlatformAdmin(me)) return routes.admin();
  if (has(me, "orders", "routing")) return routes.dashboard();
  if (has(me, "payments")) return routes.trust("payments");
  if (has(me, "payouts")) return routes.dashboard();
  if (has(me, "chat")) return routes.support();
  return STAFF_PAGES.find((p) => canOpen(p, me));
}
/** The part of the Orders desk that opens first. People with several of them start on the whole list. */
export const firstQueue = (me: Me): Queue | "" => {
  const q = queuesOf(me);
  return q.length === 1 ? q[0]! : "";
};

const HOMES: Record<Workspace, (me: Me) => string | undefined> = {
  staff: staffHome,
  booster: (me) => (takesJobs(me) ? routes.jobs() : undefined),
  seller: (me) => (isSeller(me) ? routes.sell() : undefined),
  client: (me) => (me.signed ? routes.account() : undefined),
};
/** The workspaces this person has, the most senior first. */
export const workspacesOf = (me: Me): Workspace[] =>
  (["staff", "booster", "seller", "client"] as const).filter((w) => !!HOMES[w](me));
export const homeOfWorkspace = (ws: Workspace, me: Me): string | undefined => HOMES[ws](me);

export const WORKSPACE: Record<Workspace, string> = { staff: "Staff", booster: "Booster", seller: "Seller", client: "Client" };

// ── the links of each workspace: the account menu, the side panel and the staff bar ──
export type MenuLink = { href: string; label: string; icon: string };
const link = (href: string, label: string, icon: string): MenuLink => ({ href, label, icon });
export function menuOf(ws: Workspace, me: Me): MenuLink[] {
  if (ws === "client") return me.signed ? [link(routes.account(), "My orders", "📦")] : [];
  if (ws === "seller") return isSeller(me) ? [link(routes.sell(), "Sell", "🏷️")] : [];
  const trust = tabsOf("/trust/", me).find((t) => t === "reviews" || t === "disputes");
  const all =
    ws === "booster"
      ? [link(routes.jobs(), "Jobs", "🧰"), link(routes.myProfile(), "My public profile", "🪪")]
      : [
          link(routes.dashboard(), "Orders desk", "📋"),
          link(routes.hub(), "Team hub", "👥"),
          link(routes.admin(), "Admin", "🛠️"),
          link(routes.support(), "Support inbox", "💬"),
          ...(trust ? [link(routes.trust(trust), "Reviews & problems", "⭐")] : []),
          link(routes.trust("payments"), "Payments", "💳"),
          link(routes.trust("payouts"), "Payment list", "💸"),
          link(routes.roles(), "Members", "🔑"),
        ];
  return all.filter((l) => canOpen(l.href, me));
}

// ── the editing buttons of the staff bar: each one needs the permission its save needs ──
export const TOOLS = [
  { key: "edit-site", label: "Site & icons", can: (me: Me) => has(me, "content") },
  { key: "add-game", label: "+ Game", can: (me: Me) => has(me, "catalog") },
  { key: "import-catalog", label: "Import catalog", can: (me: Me) => has(me, "catalog") },
  { key: "teams", label: "Teams", can: (me: Me) => has(me, "teams") },
  { key: "discounts", label: "Discounts", can: (me: Me) => has(me, "discounts") },
  { key: "team", label: "Discord & members", can: isPlatformAdmin },
  { key: "home-sections", label: "Arrange homepage", can: (me: Me) => has(me, "content") },
] as const;
export const toolsOf = (me: Me) => TOOLS.filter((t) => t.can(me));

/** The page a person starts on. `last` = the workspace they used last on this device, if they still have it. */
export function homeFor(me: Me, last?: Workspace | null): string {
  if (!me.signed) return routes.home();
  const ws = workspacesOf(me);
  return HOMES[last && ws.includes(last) ? last : ws[0]!](me)!;
}

/**
 * The address to go to after signing in, or null when it can't be trusted or this person may not open it.
 * Only addresses inside this site, without the GitHub Pages folder (the router adds it). The part after # is dropped:
 * it can hold a private order key.
 */
export function safeNext(next: string | null | undefined, me: Me): string | null {
  if (!next || next.length > 500) return null;
  // the same address with every layer of %-encoding taken off must still be a plain inside address
  let s = next;
  for (let i = 0; ; i++) {
    const path = s.split(/[?#]/)[0]!;
    if (!s.startsWith("/") || path.includes("//") || /[\\\u0000-\u001f\u007f]/.test(s) || /[\s:@]/.test(path)) return null;
    let d: string;
    try {
      d = decodeURIComponent(s);
    } catch {
      return null;
    }
    if (d === s) break;
    if (i === 4) return null;
    s = d;
  }
  const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
  const u = new URL(next, "https://site.invalid");
  if (u.origin !== "https://site.invalid") return null;
  let path = u.pathname;
  if (base && (path === base || path.startsWith(`${base}/`))) path = path.slice(base.length) || "/";
  if (!path.endsWith("/")) path += "/";
  if (SIGN_IN.includes(path) || !canOpen(path + u.search, me)) return null;
  return path + u.search;
}
