// Prepares site/ for deployment: copies the installer from scripts/install.sh (the one
// source of truth, also linked from the v1.0 DMG) so https://shrinktank.oknice.dev/install.sh
// always matches it. index.html is hand-written and needs no build.
//   node site/build.mjs
import { copyFileSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
copyFileSync(join(here, "../scripts/install.sh"), join(here, "install.sh"));
const html = readFileSync(join(here, "index.html"), "utf8");
for (const needle of ["https://shrinktank.oknice.dev/install.sh", "oknice<span>.</span>dev", "Urbanist OKN"]) {
  if (!html.includes(needle)) throw new Error(`index.html is missing ${needle}`);
}
console.log("site ready: index.html, og.jpg, install.sh");
