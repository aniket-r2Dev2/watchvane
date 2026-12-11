import { officialURL, CATEGORIES } from "./catalogue.mjs";
export const MAX_CUSTOM_PLATFORMS = 50;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function validateCustomPlatform(value) {
  if (!value || typeof value !== "object" || Array.isArray(value) || typeof value.id !== "string" || !UUID.test(value.id))
    throw new Error("Invalid custom platform ID.");
  const name = typeof value.name === "string" ? value.name.trim() : "";
  if (!name || name.length > 80 || /[\u0000-\u001f\u007f]/u.test(value.name)) throw new Error("Enter a platform name of 1 to 80 characters.");
  const url = typeof value.url === "string" && value.url.length <= 2048 ? officialURL(value.url.trim()) : null;
  if (!url) throw new Error("Use a public HTTPS website URL without credentials, ports, query or fragment.");
  if (!CATEGORIES.includes(value.category)) throw new Error("Choose a valid platform category.");
  return { id: value.id.toLowerCase(), name, url, category: value.category };
}
export function validateCustomPlatforms(values) {
  if (!Array.isArray(values) || values.length > MAX_CUSTOM_PLATFORMS) throw new Error("At most 50 custom platforms are supported.");
  const ids = new Set(), urls = new Set();
  return values.map(value => {
    const row = validateCustomPlatform(value);
    if (ids.has(row.id) || urls.has(row.url)) throw new Error("Duplicate custom platform.");
    ids.add(row.id); urls.add(row.url);
    return row;
  });
}
export function planCustomImport(incoming, existing) {
  const clean = validateCustomPlatforms(existing), ids = new Set(clean.map(x=>x.id)), urls = new Set(clean.map(x=>x.url));
  const additions = [];
  for (const row of validateCustomPlatforms(incoming)) {
    if (ids.has(row.id) || urls.has(row.url)) continue;
    additions.push(row); ids.add(row.id); urls.add(row.url);
  }
  if (clean.length + additions.length > MAX_CUSTOM_PLATFORMS) throw new Error("Restoring would exceed the 50 custom platform limit.");
  return additions;
}
