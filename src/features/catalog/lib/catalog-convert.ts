// Turns the raw catalog file (blazingboost-catalog.json: games, categories and service names only) into our
// import format for public.import_catalog. All descriptions below are our own words, written as drafts for the
// admin to review. Competitor notes and "from" prices only go to the private fields (ref_note, ref_price).
// Used by Admin › Import catalog (browser, loaded on demand) and by tools/prepare-catalog.mjs (node). Ported from
// legacy/source/assets/js/catalog-convert.js; the output must stay identical (tests/unit/catalog-convert.test.ts).

const RUN_TYPES_KEY = "aion-2-run-types";
const LEVEL_RANGE: Record<string, string> = {
  "aion-2": "Levels: range 1-45 step 1",
  "wow-midnight": "Levels: range 10-90 step 1",
}; // editable after import
const RATING_RANGE = "Rating: range 0-2700 step 100";

// "Summary | what you get | what you get | …" per service, by game, then by lower-case title
const COPY: Record<string, Record<string, string>> = {
  "aion-2": {
    "abyssal forge: ludra":
      "Our group clears Ludra in the Abyssal Forge with you, so you can chase its top weapons. | A full Ludra clear | Loot rolled on your character | Live updates from the run leader",
    "buy kinah":
      "Kinah handed over safely in game, in the amount you choose. | The amount you order | Handover through an in-game trade method we agree with you | No password needed",
    "corroded facility run":
      "A guided run through the Corroded Facility, timed so you collect the event rewards. | One full run | All event rewards the run gives | A booster who knows the route",
    transcendence:
      "Transcendence dungeon runs, as many as you need. | The number of runs you pick | Drops go to your character | Runs booked around your schedule",
    conquest:
      "Conquest dungeon clears for gear and weekly progress. | The number of runs you pick | Loot on your character | Fast, experienced group",
    "item level boost":
      "We raise your item level to the target you set. | Gear upgrades toward your target | A plan that fits your class | Progress updates along the way",
    "combat power boost":
      "We push your Combat Power up through gear, upgrades and enchanting. | Combat Power to your target | Upgrades on your existing gear | Advice on what to improve next",
    "daily duty":
      "Your daily tasks done every day, so you never miss a reward. | Daily tasks for the days you pick | All daily rewards | A short report each day",
    "daily dungeon":
      "Your daily dungeon entries used up for you. | Daily dungeon entries | Drops on your character | Done at a time that suits you",
    "shugo festival":
      "We finish the Shugo Festival activities for you while they run. | Festival tasks completed | Event rewards | No need to log in at set times",
    "nightmare bosses":
      "Nightmare boss kills for their rare drops. | The boss kills you order | Loot on your character | Experienced boss group",
    "ascension trials":
      "We clear the Ascension Trials for their rewards. | Trial stages you choose | Trial rewards | Clean, quick runs",
    "weekly package":
      "All your weekly content handled in one order. | Weekly dungeons and tasks | Weekly rewards | One booster for the whole week",
    "character leveling":
      "We level your character from the level you have to the level you want. | Levels in the range you pick | Main story progress on the way | Pick piloted or play along with us",
    "pet leveling":
      "We level your pets so they are ready for real content. | Pet levels you choose | Pet skills unlocked on the way | Regular progress updates",
    "rent a booster":
      "Book a booster by the hour and tell them what to do. | A skilled booster for the hours you book | Any in-game task you set | Flexible start time",
    "genus insight leveling":
      "We raise your Genus Insight so your pets get stronger. | Genus Insight levels you choose | Bonuses unlocked on the way | Progress updates",
    strongholds:
      "We take part in Stronghold content for its rewards. | Stronghold runs | Rewards on your character | Done at scheduled times",
    "sealed dungeons":
      "Sealed dungeon runs, priced per run. | The number of runs you pick | Loot on your character | Quick clears",
    "regional (green) quests":
      "We finish your regional quests across the zones you need. | Regional quests in the zones you pick | Quest rewards and reputation | A short report when done",
    "empyrean traces (feather)":
      "We collect Empyrean Traces for your feather upgrades. | Traces collected | Feather progress | Route planned for speed",
    "hidden cube collecting":
      "We find and collect hidden cubes around the world. | Cubes found in the zones you pick | Cube rewards | Progress list",
    "world farming bundle":
      "A mix of world farming tasks in one order. | Regional quests | Traces and cubes | Strongholds and sealed dungeons",
    "specific pet leveling":
      "We level the exact pet you name. | The pet you choose | Levels to your target | Pet skills unlocked on the way",
    "pet crystal farming":
      "We farm pet crystals for upgrades. | Crystals in the amount you choose | Delivered to your character | Daily progress updates",
    "pet bundle":
      "Pet leveling, insight and crystals in one order. | Pet levels | Genus Insight | Crystals for upgrades",
    "profession bundle":
      "Several crafting and gathering professions raised in one order. | The professions you pick | Levels to your target | Materials plan agreed first",
    blacksmithing:
      "We raise your Blacksmithing skill. | Skill levels you choose | Recipes learned on the way | Materials plan agreed first",
    armorsmithing:
      "We raise your Armorsmithing skill. | Skill levels you choose | Recipes learned on the way | Materials plan agreed first",
    handicrafting:
      "We raise your Handicrafting skill. | Skill levels you choose | Recipes learned on the way | Materials plan agreed first",
    alchemy:
      "We raise your Alchemy skill. | Skill levels you choose | Recipes learned on the way | Materials plan agreed first",
    cooking:
      "We raise your Cooking skill. | Skill levels you choose | Recipes learned on the way | Materials plan agreed first",
    gathering:
      "We raise your gathering skills and collect materials on the way. | Skill levels you choose | Materials kept on your character | Route planned for speed",
    "abyss points farm":
      "We farm Abyss Points for ranks and PvP gear. | The Abyss Points you order | Rank progress | Played by PvP regulars",
    battlefield:
      "Battlefield matches played for wins and rewards. | The number of matches or wins you pick | Battlefield rewards | Experienced PvP players",
    "arena of solitude":
      "Solo arena matches played for rating and rewards. | Matches or wins you pick | Arena rewards | Played by arena regulars",
    "arena of cooperation":
      "Group arena matches with a coordinated team. | Matches or wins you pick | Arena rewards | A team that plays together",
    "all pets bundle": "Every pet service together at one price. | Pet leveling | Genus Insight | Crystals",
    "starter package":
      "A quick start for new or returning players. | Leveling help | First gear upgrades | Daily tasks for the first days",
    "advanced package":
      "The next step after leveling: gear, dungeons and dailies. | Dungeon runs | Gear upgrades | Daily and weekly tasks",
    "endgame package":
      "Top-end content handled for a strong endgame character. | Endgame dungeons | Combat Power upgrades | Weekly content",
  },
  "wow-midnight": {
    "custom mythic+ runs":
      "Mythic+ dungeons at the key level and run count you choose. | The runs you order | Timed keys on the level you pick | End-of-run loot and weekly vault progress",
    "mythic+10 (selfplay)":
      "A +10 dungeon with you playing alongside our group. | One +10 run | Loot and vault progress | Experienced group",
    "mythic+ key bundle 3+1 / 6+2":
      "A bundle of Mythic+ runs with bonus runs included. | The runs in the bundle you pick | Bonus runs | Weekly vault progress",
    "keystone hero / master / legend / myth":
      "We push your Mythic+ rating to the achievement you want. | The rating achievement you pick | Title or mount reward where the achievement gives one | Runs booked around your time",
    "season champion / hero achievements":
      "Season achievements for Mythic+ done with our group. | The achievement you pick | Its rewards | Progress updates",
    "trinket farming":
      "We run the dungeons that drop the trinket you want. | Runs until the trinket drops, or a set number of runs | Other loot on the way | Progress updates",
    "hourly rental":
      "Book a booster or a group by the hour. | The hours you book | Any task you set | Flexible start time",
    "training plan / coaching":
      "A coach watches how you play and gives you a plan to improve. | A review of your play | A written plan | A follow-up session",
    "current raid: normal / heroic / mythic":
      "The current raid on the difficulty you choose. | Full clear or the bosses you pick | Loot on your character | Scheduled raid times",
    "ahead of the curve":
      "We get you the Ahead of the Curve achievement for the current raid. | The final boss on Heroic | The achievement | Loot on your character",
    "loot sharing run":
      "A raid run where loot is shared with other buyers. | A raid clear | Your share of the loot | Scheduled times",
    "premium loot run":
      "A raid run with a group built so more loot can go to you. | A raid clear | Priority on loot for your armor type | Scheduled times",
    "single boss kill":
      "One raid boss of your choice. | The boss you pick | Its loot on your character | Quick booking",
    "raid bundle": "Several raid services together at a better price. | Raid clears | Achievements | Loot",
    "hourly pve coaching":
      "Hourly coaching for raids and dungeons. | The hours you book | Live tips | A short plan after",
    "item level boost":
      "We raise your item level to the target you set. | Gear toward your target | A plan that fits your class | Progress updates",
    "full hero track":
      "Your gear filled with Hero track items. | Hero track gear in every slot we can reach | Upgrades | Progress updates",
    "full mythic raid gear": "Mythic raid gear across your slots. | Mythic raid items | Upgrades | Scheduled runs",
    "full mythic+ gear": "Gear from Mythic+ and the weekly vault. | Mythic+ items | Vault choices | Progress updates",
    "full pvp bis gear":
      "The best PvP gear for your class and spec. | PvP gear set | Upgrades | Played by PvP regulars",
    "conquest / honor set":
      "A PvP set from Conquest or Honor. | The set you pick | Upgrades | Points farmed on the way",
    "entry gearing bundle":
      "A quick gear-up for a fresh max-level character. | Starter gear | First dungeons | Advice on next steps",
    "reroll (fotm) package":
      "A new main brought up fast so you can switch class. | Leveling | First gear | Ready for groups",
    "2v2 / 3v3 rating boost":
      "We raise your arena rating from where you are to where you want to be. | The rating range you pick | Rewards on the way | Pick piloted or play along with us",
    "solo shuffle":
      "Solo Shuffle rounds played for rating and rewards. | Rating or rounds you pick | Rewards on the way | Played by arena regulars",
    gladiator:
      "We help you reach the Gladiator title for this season. | Rating and wins needed | Title and mount | Weekly progress updates",
    "rank 1 achievements":
      "Top-rank PvP achievements with high-rated players. | The achievement you pick | Its rewards | Scheduled sessions",
    "conquest points":
      "We farm Conquest for your PvP gear. | The points you order | Gear upgrades if you want them | Progress updates",
    "elite pvp set": "The Elite PvP look for your character. | The Elite set | The rating it needs | Progress updates",
    "arena coaching":
      "Hourly arena coaching from experienced players. | The hours you book | Live tips | A short plan after",
    "pvp bundle": "Several PvP services together at a better price. | Rating | Gear | Achievements",
    "rated battleground rating":
      "We raise your rated battleground rating. | The rating range you pick | Rewards on the way | Coordinated team",
    "battleground wins":
      "Battleground wins for quests and achievements. | The wins you order | Honor on the way | Quick queues",
    "delve clears (tier 8+)":
      "High tier Delve clears for loot and vault progress. | The clears you order | Loot on your character | Weekly vault progress",
    "delve tier unlock": "We unlock the Delve tier you need. | Tier unlocked | Loot on the way | Progress updates",
    "delve achievements & titles":
      "Delve achievements and titles done with our group. | The achievement you pick | Its rewards | Progress updates",
    "delve companion leveling":
      "We level your Delve companion. | Companion levels you choose | Abilities unlocked on the way | Progress updates",
    "leveling 1–90 (selfplay)":
      "We level your character with you playing along. | Levels in the range you pick | Story progress on the way | Pick piloted or play along with us",
    "allied race unlock":
      "We finish the steps to unlock the allied race you want. | Reputation and quests needed | The race unlocked | Progress updates",
    "power start bundle (leveling + dungeons + delves)":
      "Leveling, dungeons and Delves in one order for a strong start. | Leveling | First dungeons | First Delves",
    "battle package (80–90 + 8× m+10)":
      "The last levels plus a set of +10 dungeons. | Levels 80 to 90 | Eight +10 runs | Gear from the runs",
    "retail gold eu":
      "Gold on EU servers in the amount you choose. | The gold you order | Safe in-game handover | No password needed",
    "retail gold us":
      "Gold on US servers in the amount you choose. | The gold you order | Safe in-game handover | No password needed",
    "mythic 0 dungeons":
      "Mythic 0 dungeon runs for early gear. | The runs you order | Loot on your character | Quick booking",
    "heroic dungeons":
      "Heroic dungeon runs for gear and quests. | The runs you order | Loot on your character | Quick booking",
    "pvp mounts":
      "PvP mounts earned through rating or achievements. | The mount you pick | What it takes to earn it | Progress updates",
    "black market mounts":
      "Help getting mounts from the Black Market. | Gold planning | Bidding help | Progress updates",
    "raid / dungeon drop mounts":
      "Farm runs for the mount you want from raids or dungeons. | The runs you order | Every chance at the mount | Other loot on the way",
    "mount farming consultation":
      "A short call to plan your mount farming. | A list of mounts you can get | A farming route | Time estimates",
    "current patch campaign":
      "We finish the current patch story for you. | Campaign chapters | Rewards | Progress updates",
    "expansion campaign": "We finish the expansion story for you. | Campaign chapters | Rewards | Progress updates",
    "mage tower challenges":
      "Mage Tower challenges for their rewards. | The challenge you pick | Its reward | Played by experienced players",
    timewalking: "Timewalking dungeons for their weekly rewards. | Runs you order | Weekly rewards | Quick booking",
    "housing xp & achievements":
      "We raise your house level and finish housing achievements. | Housing XP | Achievements you pick | Progress updates",
    "decor farming":
      "We farm decor items for your house. | The items you order | Delivered to your collection | Progress updates",
    "housing bundle": "Housing XP, achievements and decor together. | Housing XP | Achievements | Decor",
    "world events":
      "We finish world events and holiday activities. | Events you pick | Their rewards | Progress updates",
    "honor / conquest farming":
      "Honor and Conquest farmed for your PvP gear. | Points you order | Gear upgrades if you want them | Progress updates",
    professions:
      "We level your professions. | Skill levels you choose | Recipes on the way | Materials plan agreed first",
    "pve bundle": "Several PvE services together at a better price. | Raids | Mythic+ | Gear",
    "weekly deals": "This week's discounted services. | The deal you pick | A lower price | Limited time",
    "custom request":
      "Tell us what you need and we send you a price. | A personal quote | A booster matched to the job | No payment until you agree",
  },
};

// generic text for the default categories of other games, and for any service without its own text
const CATEGORY_TEXT: Record<string, string> = {
  "Rank / Rating boost": "Climb to the rank or rating you want.",
  Leveling: "Levels and progress, without the grind.",
  "Gear / Power": "Stronger gear and a higher power level.",
  "Raids & Dungeons": "Group content with an experienced team.",
  "Farming & Currency": "In-game currency and materials farmed for you.",
  "Achievements & Unlocks": "Titles, achievements and unlocks.",
  Coaching: "Learn from experienced players.",
  Bundles: "Several services together at a better price.",
  "Request a service": "Something not listed? Ask for a quote.",
};
const DEFAULT_SERVICE =
  "We handle this for you, start to finish. | Done by an experienced booster | Progress updates | Support in chat";

type RawService = {
  title: string;
  modes?: unknown;
  option_hint?: string;
  options?: string[];
  unit?: string;
  eta?: string;
  ref_price?: unknown;
  notes?: string;
};
type RawCategory = { category: string; badge?: string; services?: RawService[] };
export type RawCatalog = {
  games: Array<{ slug: string; name: string; status?: string; badge?: string; group?: string }>;
  catalog?: Record<string, unknown>;
  other_games_default_categories?: string[];
};
export type ImportGame = {
  slug: string;
  name: string;
  status: string;
  badge?: string;
  group?: string;
  run_types?: string[];
};
export type ImportCategory = { game: string; name: string; description?: string; badge?: string };
export type ImportService = {
  game: string;
  category: string;
  title: string;
  summary: string;
  includes: string[];
  options?: string[];
  tags?: string[];
  unit?: string;
  eta?: string;
  ref_price?: number;
  ref_note?: string;
};
export type CatalogImport = { games: ImportGame[]; categories: ImportCategory[]; services: ImportService[] };

const lc = (s: unknown) =>
  String(s || "")
    .trim()
    .toLowerCase();
function modesLine(modes: unknown) {
  return Array.isArray(modes) && modes.length
    ? `Mode: ${modes.map((m) => String(m).replace(/^selfplay$/i, "Selfplay")).join(" | ")}`
    : null;
}
function optionLines(game: string, s: RawService) {
  const out: string[] = [],
    m = modesLine(s.modes);
  if (m) out.push(m);
  if (/level/i.test(s.option_hint || "")) out.push(LEVEL_RANGE[game] || "Levels: range 1-60 step 1");
  if (/rating/i.test(s.option_hint || "")) out.push(RATING_RANGE);
  for (const h of s.options || []) {
    const t = lc(h);
    if (t === "key level") out.push("Key level: Level 10 | Level 12 | Level 15 | Level 18 | Level 20");
    else if (t.startsWith("selfplay") || t.startsWith("piloted")) {
      if (!m) out.push("Mode: Selfplay | Piloted");
    } else if (t.startsWith("region")) out.push("Region: EU | US");
    else if (t.startsWith("armor")) out.push("Armor stack: No | Yes");
    else if (t === "difficulty") out.push("Difficulty: Normal | Heroic | Mythic");
    else if (t.startsWith("loot")) out.push("Loot: Loot sharing | Premium (armor stack) | Unsaved");
    else if (t.startsWith("bosses")) out.push("Bosses: Full clear | Single boss");
    // "Number of runs" is the quantity in the cart, so it needs no option
  }
  return [...new Set(out)];
}
// which AION 2 run types fit a service (shown as tags and filter chips on the game page)
function runTags(game: string, cat: string, title: string, runTypes: string[]) {
  if (!runTypes.length || game !== "aion-2") return [];
  const c = lc(cat),
    t = lc(title);
  if (c === "sanctuary") return runTypes;
  if (c === "dungeons" || c === "corroded facility" || t === "nightmare bosses")
    return runTypes.filter((r) => /full clear|high speed/i.test(r));
  return [];
}

export function convertCatalog(raw: RawCatalog): CatalogImport {
  if (!raw || !Array.isArray(raw.games)) throw new Error("This is not a catalog file (no games list)");
  const cat = raw.catalog || {},
    rt = cat[RUN_TYPES_KEY],
    runTypes = Array.isArray(rt) ? (rt as string[]) : [];
  const defaults = Array.isArray(raw.other_games_default_categories) ? raw.other_games_default_categories : [];
  const games: ImportGame[] = [],
    categories: ImportCategory[] = [],
    services: ImportService[] = [];
  for (const g of raw.games) {
    const slug = lc(g.slug);
    if (!slug) continue;
    const row: ImportGame = { slug, name: g.name, status: g.status || "Coming soon" };
    if (g.badge) row.badge = String(g.badge).toLowerCase();
    if (g.group) row.group = g.group;
    if (slug === "aion-2" && runTypes.length) row.run_types = runTypes;
    games.push(row);
    const ownRaw = cat[slug];
    const own = Array.isArray(ownRaw) ? (ownRaw as RawCategory[]) : null;
    if (!own) {
      for (const n of defaults) categories.push({ game: slug, name: n, description: CATEGORY_TEXT[n] || "" });
      continue;
    }
    for (const c of own) {
      categories.push({ game: slug, name: c.category, ...(c.badge ? { badge: String(c.badge).toLowerCase() } : {}) });
      for (const s of c.services || []) {
        const [summary = "", ...includes] = (COPY[slug]?.[lc(s.title)] || DEFAULT_SERVICE)
          .split("|")
          .map((x) => x.trim());
        const opts = optionLines(slug, s),
          tags = runTags(slug, c.category, s.title, runTypes);
        services.push({
          game: slug,
          category: c.category,
          title: s.title,
          summary,
          includes,
          ...(opts.length ? { options: opts } : {}),
          ...(tags.length ? { tags } : {}),
          ...(/hour/i.test(s.unit || "") ? { unit: "/ hour" } : /1m/i.test(s.unit || "") ? { unit: "/ 1M" } : {}),
          ...(s.eta ? { eta: String(s.eta).replace(/^starts in\s*/i, "") } : {}),
          ...(typeof s.ref_price === "number" ? { ref_price: s.ref_price } : {}),
          ...(s.notes ? { ref_note: String(s.notes) } : {}),
        });
      }
    }
  }
  return { games, categories, services };
}
// already in our format (games + categories + services lists)? then send it as it is
export const toImport = (raw: unknown): CatalogImport => {
  const r = raw as Partial<CatalogImport> | null;
  return r && Array.isArray(r.services) && Array.isArray(r.categories)
    ? (r as CatalogImport)
    : convertCatalog(raw as RawCatalog);
};
