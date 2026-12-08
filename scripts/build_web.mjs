import { readFile, rm, mkdir, copyFile, readdir } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";
import { gzipSync } from "node:zlib";
import { validateCatalogue } from "../web/src/catalogue.mjs";
const root = fileURLToPath(new URL("../", import.meta.url));
const out = path.join(root, "web", "dist");
const src = path.join(root, "web", "src");
const cataloguePath = path.join(root, "StreamHub", "platforms.json");
const data = await readFile(cataloguePath);
if (data.length > 128 * 1024) throw new Error("Catalogue exceeds size limit");
const entries = validateCatalogue(JSON.parse(data));
const sources = ["index.html", "app.css", "app.mjs", "catalogue.mjs", "library.mjs", "storage.mjs", "discovery.mjs", "movies.mjs", "schedule.mjs", "recommendations.mjs", "preferences.mjs", "custom-platforms.mjs", "_headers"];
await rm(out, { recursive: true, force: true });
await mkdir(out, { recursive: true });
for (const name of sources) await copyFile(path.join(src, name), path.join(out, name));
for (const name of ["tokens.css", "mark.svg", "favicon.svg"]) await copyFile(path.join(root, "docs", "brand", name), path.join(out, name));
await copyFile(cataloguePath, path.join(out, "catalogue.json"));
let total = 0;
for (const name of await readdir(out)) {
  if (!/\.(html|css|mjs|svg|json)$/.test(name)) continue;
  const bytes = await readFile(path.join(out, name));
  if (/\u2014|&m[d]ash;|&#0*8212;|&#x0*2014;/i.test(bytes.toString("utf8"))) {
    throw new Error("Forbidden punctuation in " + name);
  }
  if (/\.(html|css|mjs)$/.test(name)) total += gzipSync(bytes).length;
}
if (total > 150 * 1024) throw new Error("Compressed shell exceeds 150 KiB");
console.log("Static build: " + entries.length + " platforms; " + total + " compressed shell bytes");
