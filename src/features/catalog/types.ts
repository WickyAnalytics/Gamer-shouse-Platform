import type {
  CategoryData,
  FaqData,
  GameData,
  MemberData,
  PageData,
  ReviewData,
  ServiceData,
  SiteData,
  TeamData,
} from "./data-types";
export type * from "./data-types";

type Base<K extends string, D> = {
  id: string;
  kind: K;
  data: D;
  visible: boolean;
  sort_order: number;
  team_id?: string;
  created_at?: string;
  updated_at?: string;
  /** a category that only exists because a service names it (not a saved row yet) */
  derived?: boolean;
};
export type SiteRow = Base<"site", SiteData>;
export type GameRow = Base<"game", GameData>;
export type CategoryRow = Base<"category", CategoryData>;
export type ServiceRow = Base<"service", ServiceData>;
export type PageRow = Base<"page", PageData>;
export type FaqRow = Base<"faq", FaqData>;
export type MemberRow = Base<"member", MemberData>;
export type ReviewRow = Base<"review", ReviewData>;
export type TeamItemRow = Base<"team", TeamData>;
export type ItemRow =
  SiteRow | GameRow | CategoryRow | ServiceRow | PageRow | FaqRow | MemberRow | ReviewRow | TeamItemRow;
export type Kind = ItemRow["kind"];
export type RowOf<K extends Kind> = Extract<ItemRow, { kind: K }>;

/** Where the catalog came from: the database, the built-in starter content (no backend), or "empty" (backend on, no rows). */
export type Source = "db" | "seed" | "empty";

/** The storefront state every page builds from (legacy app.js `state`). */
export type Catalog = {
  source: Source;
  site: SiteRow;
  items: ItemRow[]; // everything except the site row, sorted by sort_order
  teamMissing?: boolean;
};

/** What the visitor may see: admins also see hidden rows (legacy ctx()). */
export type ViewCtx = { admin: boolean };
