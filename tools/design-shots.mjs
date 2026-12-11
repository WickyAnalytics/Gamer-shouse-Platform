// Screenshots for design reviews: every page in the list at 390, 768 and 1440 px wide.
//   node tools/design-shots.mjs <base-url> <out-folder> [page-name ...]
// e.g. node tools/design-shots.mjs https://wickyanalytics.github.io/Gamer-shouse-Platform/ docs/design/shots/before
//      node tools/design-shots.mjs http://127.0.0.1:4173/Gamer-shouse-Platform/ docs/design/shots/stage-1 design
// Pictures are JPEG (quality 72) to keep the repo small. Animations are frozen so the shots are stable.
import { chromium } from "@playwright/test";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

const [base, out, ...only] = process.argv.slice(2);
if (!base || !out) {
  console.error("usage: node tools/design-shots.mjs <base-url> <out-folder> [page-name ...]");
  process.exit(1);
}
const PAGES = {
  home: "./",
  game: "game/aion-2/",
  service: "service/a07f7f57-aa8e-401e-aed1-4108908ce561/",
  track: "track/",
  login: "login/",
  signup: "signup/",
  account: "account/",
  design: "design/",
  boosting: "boosting/",
  games: "games/",
  marketplace: "marketplace/",
  notfound: "this-page-does-not-exist/",
  // open states, shot on the Aion 2 page: the menu panel, and the cart drawer with one item in it
  menu: "game/aion-2/#menu",
  cart: "game/aion-2/#cart",
  checkout: "game/aion-2/#checkout",
  team: "team/gamers-house/",
  pages: "pages/",
};
const STATES = new Set(["menu", "cart", "checkout"]);
const WIDTHS = [390, 768, 1440];
const names = only.length ? only : Object.keys(PAGES);
mkdirSync(out, { recursive: true });

const browser = await chromium.launch();
for (const w of WIDTHS) {
  const ctx = await browser.newContext({
    viewport: { width: w, height: w < 600 ? 844 : 900 },
    reducedMotion: "reduce",
  });
  const page = await ctx.newPage();
  for (const n of names) {
    const url = new URL(PAGES[n] ?? n, base).href;
    await page.goto("about:blank"); // a fresh document each time (the open states share one page)
    try {
      await page.goto(url, { waitUntil: "networkidle", timeout: 45000 });
    } catch {
      await page.goto(url, { waitUntil: "load", timeout: 45000 }).catch(() => {});
    }
    // hide the cookie bar so it does not cover the page
    await page.addStyleTag({ content: "#cookie-bar{display:none!important}" }).catch(() => {});
    await page.waitForTimeout(600);
    if (n === "menu") await page.locator("#menu-btn").click();
    if (n === "cart" || n === "checkout") {
      await page.locator(".svc .btn.primary").first().click();
      await page.locator(".hdr-cart").click();
    }
    if (n === "checkout") {
      await page.waitForTimeout(500);
      await page.locator(".cd .btn.primary").first().click();
    }
    if (STATES.has(n)) await page.waitForTimeout(700);
    const file = join(out, `${n}-${w}.jpg`);
    await page.screenshot({ path: file, fullPage: !STATES.has(n), type: "jpeg", quality: 72 });
    if (n === "cart" || n === "checkout") await page.evaluate(() => localStorage.clear());
    console.log(file);
  }
  await ctx.close();
}
await browser.close();
