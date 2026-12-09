// Option lines used by both the JS tests and the JS ↔ SQL parity test. Add a line here when you find an edge case.
export const OPTION_LINES = [
  "Run type: Selfplay | Pilot +15",
  "Priority: Normal | Express +50%",
  "Loot: Shared | Full loot x2",
  "Loot: Shared | Full loot X2 | Mega ×3",
  "Speed: Normal|Fast +$10|Faster + 20|Fastest +12.5%",
  "Mult: One | Half x0.5 | Weird x 1.25",
  "No price: A | B | C",
  "Spaces:   A   |   B +5   |  ",
  "Empty group:",
  "no colon here | +5",
  ":nameless | +5",
  "Time: 10:00 | 12:00 +5",
  "Text after: Choice +15 extra | Other",
  "Zero: Free +0 | Paid +0.99",
  "Arabic: عادي | سريع +10",
  "Pipes: A || B +2 |",
  "Big: Base | Huge +1000000",
  "Pct only: +10%",
  // range options (Phase 2)
  "Levels: range 1-60",
  "Levels: range 1-60 step 1 @ 2",
  "Rating: range 0-2400 step 100 @ 12.5 | 1800-2100 @ 20 | 2100-2400 @ 35",
  "Rating: RANGE 0 - 3000 step 50 @ $4",
  "Bad step: range 1-10 step 4 @ 2",
  "Backwards: range 10-1 @ 2",
  "Bad bracket: range 1-10 @ 2 | oops",
  "Bracket backwards: range 1-10 @ 2 | 5-3 @ 1",
  "Too many: range 0-100000 @ 1",
  "Not range: ranged 1-10",
  "Level: range 1-10 @ 2 | 3-5 @ 1 | 4-8 @ 9",
  // add-on groups (Phase 4): "+" before the name = tick any number of choices
  "+Extras: Stream +10 | Priority +20% | VOD review +5",
  "+ Spaced: A +1 | B x2",
  "+: nameless +5",
  "+Levels: range 1-60 @ 2",
  "++Double: A +1",
];
// [option lines, picked choice index per line] → for unitPrice / opt_price parity
export const PRICE_CASES = [
  { price: "20", options: ["Run type: Selfplay | Pilot +15"], picks: [1] },
  { price: "$20", options: ["Run type: Selfplay | Pilot +15", "Priority: Normal | Express +50%"], picks: [1, 1] },
  {
    price: "10",
    options: ["Loot: Shared | Full loot x2", "Speed: Normal|Fast +$10|Faster + 20|Fastest +12.5%"],
    picks: [1, 3],
  },
  { price: "7.5", options: ["Mult: One | Half x0.5 | Weird x 1.25"], picks: [2] },
  { price: "99", options: [], picks: [] },
  { price: "5", options: ["A: x | y +1"], picks: [9] }, // out of range → last choice
  { price: "5", options: ["A: x | y +1"], picks: [-3] }, // negative → first choice
  { price: "Quote", options: ["A: x | y +1"], picks: [1] }, // no number → no price
  // lines that are not option groups must not shift the picks of the lines after them
  { price: "10", options: ["Read the notes first", "A: x | y +5"], picks: [1] },
  { price: "10", options: ["", "A: x | y +5", "B: p | q x2"], picks: [1, 1] },
  { price: "10", options: [":nameless | +7", "A: x | y +5"], picks: [1] },
  { price: "10", options: ["Empty:", "A: x | y +5"], picks: [1] },
  // range picks are "from-to"; a bad pick falls back to the smallest range on the website
  { price: "0", options: ["Levels: range 1-60 step 1 @ 2"], picks: ["1-60"] },
  { price: "5", options: ["Levels: range 1-60 step 1 @ 2"], picks: ["10-11"] },
  { price: "5", options: ["Levels: range 1-60 step 1 @ 2"], picks: [undefined] },
  {
    price: "0",
    options: ["Rating: range 0-2400 step 100 @ 12.5 | 1800-2100 @ 20 | 2100-2400 @ 35"],
    picks: ["1500-2400"],
  },
  { price: "0", options: ["Level: range 1-10 @ 2 | 3-5 @ 1 | 4-8 @ 9"], picks: ["1-10"] },
  {
    price: "10",
    options: ["Mode: Piloted | Selfplay +20%", "Levels: range 1-50 @ 0.35", "Speed: Normal | Express x1.5"],
    picks: [1, "3-47", 1],
  },
  { price: "10", options: ["Note line", "Levels: range 1-50 @ 0.1", "A: x | y +5"], picks: ["1-50", 1] },
  // add-on picks are lists of ticked indexes
  {
    price: "100",
    options: ["Mode: Selfplay | Pilot +15", "+Extras: Stream +10 | Priority +20% | VOD review +5"],
    picks: [1, [0, 1]],
  },
  { price: "100", options: ["+Extras: Stream +10 | Priority +20% | VOD review +5"], picks: [[]] },
  { price: "100", options: ["+Extras: Stream +10 | Priority +20% | VOD review +5"], picks: [undefined] },
  {
    price: "40",
    options: ["+Extras: Stream +10 | Priority +20% | VOD review +5", "Speed: Normal | Express x1.5"],
    picks: [[2, 2, 9, -1], 1],
  },
  { price: "40", options: ["+ Spaced: A +1 | B x2", "+Levels: range 1-60 @ 2"], picks: [[0, 1], [0]] },
];
