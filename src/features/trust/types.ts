// Shapes returned by the 16_trust.sql RPCs (review_json, reviews_public, team_profile, booster_profile, boosters_public).
export type Review = {
  id: string;
  rating: number;
  body: string;
  author: string;
  game?: string | null;
  service_id?: string | null;
  service?: string | null;
  team?: { slug: string; name: string } | null;
  booster?: { slug: string; name: string } | null;
  verified?: boolean;
  source?: string;
  featured_home?: boolean;
  featured_team?: boolean;
  reply?: string | null;
  reply_by?: string | null;
  reply_at?: string | null;
  at?: string;
};
export type Avg = { avg: number | string | null; count: number; verified?: number };
export type ReviewsPublic = { items: Review[]; site: Avg | null; teams: Record<string, { avg: number; count: number }> };
export type BoosterCard = {
  slug: string;
  name: string;
  avatar?: string | null;
  games?: string[] | null;
  roles?: string | null;
  teams?: string[] | null;
  rating?: number | string | null;
  reviews?: number;
};
export type OrderStats = { completed: number; avg_hours: number | null; response_minutes: number | null };
export type TeamProfile = {
  team: {
    id: string;
    slug: string;
    name: string;
    type?: string;
    tagline?: string | null;
    description?: string | null;
    logo?: string | null;
    banner?: string | null;
    gallery?: string[] | null;
    games?: string[] | null;
    discord_invite?: string | null;
    listed?: boolean;
    views?: number;
    is_host?: boolean;
  };
  members: Array<{ slug: string; name: string; avatar?: string | null; roles?: string | null; games?: string[] | null; leader?: boolean }>;
  stats: OrderStats | null;
  rating: Avg | null;
  reviews: Review[];
  can_edit: boolean;
};
export type BoosterProfile = {
  booster: {
    slug: string;
    name: string;
    avatar?: string | null;
    banner?: string | null;
    bio?: string | null;
    games?: string[] | null;
    roles?: string | null;
    rank?: string | null;
    region?: string | null;
    gallery?: string[] | null;
    views?: number;
    visible?: boolean;
    since?: string;
  };
  teams: Array<{ slug: string; name: string; type?: string; logo?: string | null; leader?: boolean }>;
  stats: OrderStats | null;
  rating: Avg | null;
  reviews: Review[];
  mine: boolean;
};
