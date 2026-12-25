// tests/preview/screenshot.mjs [name-filter]
// Screenshots every tests/preview/html/*.html page (written by record.lua) into tests/preview/out/*.png
// using Playwright (chromium), at device scale factor 2 and a viewport sized to the page's `.stage`. An
// optional filter argument only screenshots names containing it. Playwright is resolved from the
// sidequest-guild website's node_modules (this addon repo has no JS toolchain of its own).
import { readdirSync, mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";
import path from "node:path";

const WEBSITE_PKG = "/Users/coffee/git/public/sidequest-guild/website/website/package.json";
const requireFromWebsite = createRequire(WEBSITE_PKG);
const { chromium } = requireFromWebsite("playwright");
const here = path.dirname(fileURLToPath(import.meta.url));
const htmlDir = path.join(here, "html");
const outDir = path.join(here, "out");
mkdirSync(outDir, { recursive: true });

const filter = process.argv[2];
const files = readdirSync(htmlDir)
  .filter((f) => f.endsWith(".html"))
  .filter((f) => !filter || f.includes(filter));

const browser = await chromium.launch();
const page = await browser.newPage({ deviceScaleFactor: 2 });

for (const file of files) {
  const name = file.replace(/\.html$/, "");
  const fileUrl = "file://" + path.join(htmlDir, file);
  await page.goto(fileUrl);
  const stage = await page.$(".stage");
  const box = await stage.boundingBox();
  await page.setViewportSize({
    width: Math.ceil(box.width),
    height: Math.ceil(box.height),
  });
  await page.screenshot({ path: path.join(outDir, name + ".png") });
  console.log("captured", name + ".png");
}

await browser.close();
console.log(`Done: ${files.length} screenshot(s) in ${outDir}`);
