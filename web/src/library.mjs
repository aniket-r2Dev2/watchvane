import { validatePreferences } from "./preferences.mjs";
import { validateCustomPlatforms, planCustomImport } from "./custom-platforms.mjs";
const MAX_BACKUP_BYTES = 8 * 1024 * 1024;
const MAX_ITEMS = 10000;
const MAX_EVENTS = 50000;
const MAX_FAVORITES = 100;
const REFERENCE_EPOCH_MS = 978307200000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KINDS = new Set(["movie", "show", "bookmark"]);
const ACTIONS = new Set(["markedWatched", "markedUnwatched", "openedLink"]);

const isRecord = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
const validMilliseconds = (value) => typeof value === "number" && Number.isFinite(value) && Math.abs(value) <= 8.64e15;
const validDate = (value) => typeof value === "number" && Number.isFinite(value) &&
  validMilliseconds(REFERENCE_EPOCH_MS + value * 1000);

export function toNativeDate(milliseconds) {
  if (!validMilliseconds(milliseconds)) throw new Error("Invalid date");
  return (milliseconds - REFERENCE_EPOCH_MS) / 1000;
}
export function fromNativeDate(seconds) {
  if (!validDate(seconds)) throw new Error("Invalid date");
  return REFERENCE_EPOCH_MS + seconds * 1000;
}
export function validateLibraryFields({ title, kind, link }) {
  if (typeof title !== "string") throw new Error("Enter a title between 1 and 200 characters.");
  const cleanTitle = title.trim();
  if (!cleanTitle || cleanTitle.length > 200 || /[\u0000-\u001f\u007f]/u.test(cleanTitle)) {
    throw new Error("Enter a title between 1 and 200 characters.");
  }
  if (!KINDS.has(kind)) throw new Error("Choose a valid entry type.");
  if (!(link === undefined || link === null || typeof link === "string")) {
    throw new Error("Use a valid HTTPS link without embedded credentials.");
  }
  const value = typeof link === "string" ? link.trim() : "";
  if (!value) {
    if (kind === "bookmark") throw new Error("Bookmarks require a valid HTTPS link.");
    return { title: cleanTitle, kind, link: null };
  }
  if (value.length > 4096 || /[\s\\\u0000-\u001f\u007f]/u.test(value)) {
    throw new Error("Use a valid HTTPS link without embedded credentials.");
  }
  let url;
  try { url = new URL(value); } catch { throw new Error("Use a valid HTTPS link without embedded credentials."); }
  if (url.protocol !== "https:" || !url.hostname || url.username || url.password) {
    throw new Error("Use a valid HTTPS link without embedded credentials.");
  }
  return { title: cleanTitle, kind, link: url.href };
}

export function parseLibraryBackup(text) {
  if (typeof text !== "string" || new TextEncoder().encode(text).byteLength > MAX_BACKUP_BYTES) {
    throw new Error("This backup exceeds the supported 8 MiB size.");
  }
  let source;
  try { source = JSON.parse(text); } catch { throw new Error("This backup is not valid JSON."); }
  if (!isRecord(source) || source.schemaVersion !== 1 ||
      !Array.isArray(source.items) || source.items.length > MAX_ITEMS ||
      !Array.isArray(source.events) || source.events.length > MAX_EVENTS) {
    throw new Error("This backup is invalid or uses an unsupported format.");
  }
  const itemIDs = new Set();
  const itemsByID = new Map();
  const items = source.items.map((raw) => {
    if (!isRecord(raw) || typeof raw.id !== "string" || !UUID.test(raw.id) ||
        itemIDs.has(raw.id.toLowerCase()) ||
        !(raw.link === undefined || raw.link === null || typeof raw.link === "string") || !validDate(raw.createdAt) ||
        !(raw.watchedAt === undefined || raw.watchedAt === null || validDate(raw.watchedAt))) {
      throw new Error("This backup contains an invalid or duplicate library entry.");
    }
    const clean = validateLibraryFields({ title: raw.title, kind: raw.kind, link: raw.link });
    const watchedAt = raw.watchedAt == null ? null : fromNativeDate(raw.watchedAt);
    if (clean.kind === "bookmark" && watchedAt !== null) {
      throw new Error("Bookmarks cannot have a watched status.");
    }
    const id = raw.id.toLowerCase();
    itemIDs.add(id);
    const item = { id, ...clean, createdAt: fromNativeDate(raw.createdAt), watchedAt };
    itemsByID.set(id, item);
    return item;
  });
  const eventIDs = new Set();
  const events = source.events.map((raw) => {
    if (!isRecord(raw) || typeof raw.id !== "string" || !UUID.test(raw.id) ||
        eventIDs.has(raw.id.toLowerCase()) || typeof raw.itemID !== "string" ||
        !UUID.test(raw.itemID) || !ACTIONS.has(raw.action) || !validDate(raw.date)) {
      throw new Error("This backup contains an invalid or duplicate activity entry.");
    }
    const itemID = raw.itemID.toLowerCase();
    const item = itemsByID.get(itemID);
    if (!item || (item.kind === "bookmark" && raw.action !== "openedLink")) {
      throw new Error("This backup contains activity for an unknown or incompatible entry.");
    }
    const id = raw.id.toLowerCase();
    eventIDs.add(id);
    return { id, itemID, action: raw.action, date: fromNativeDate(raw.date) };
  });
  let favoritePlatformIDs = [], preferences = null, customPlatforms = [];
  if (source.webExtension !== undefined) {
    const extension = source.webExtension;
    if (!isRecord(extension) || extension.schemaVersion !== 1 ||
        !Array.isArray(extension.favoritePlatformIDs) || extension.favoritePlatformIDs.length > MAX_FAVORITES) {
      throw new Error("This backup contains an unsupported Watchvane web extension.");
    }
    if (Object.hasOwn(extension, "discoveryPreferences")) preferences = validatePreferences(extension.discoveryPreferences);
    if (Object.hasOwn(extension, "customPlatforms")) customPlatforms = validateCustomPlatforms(extension.customPlatforms);
    const seen = new Set();
    favoritePlatformIDs = extension.favoritePlatformIDs.map((id) => {
      if (typeof id !== "string" || !UUID.test(id) || seen.has(id.toLowerCase())) {
        throw new Error("This backup contains invalid or duplicate provider favorites.");
      }
      seen.add(id.toLowerCase());
      return id.toLowerCase();
    });
  }
  return { schemaVersion: 1, items, events, favoritePlatformIDs, preferences, customPlatforms };
}

export function createLibraryBackup(items, events, favorites = new Set(), preferences = null, customPlatforms = []) {
  const backup = {
    schemaVersion: 1,
    items: [...items].sort((a, b) => a.createdAt - b.createdAt).map((item) => {
      const clean = validateLibraryFields(item);
      if (!UUID.test(item.id) || !Number.isFinite(item.createdAt) ||
          !(item.watchedAt === null || Number.isFinite(item.watchedAt)) ||
          (clean.kind === "bookmark" && item.watchedAt !== null)) throw new Error("Local library data is invalid.");
      const output = { id: item.id.toLowerCase(), title: clean.title, kind: clean.kind,
        createdAt: toNativeDate(item.createdAt) };
      if (clean.link !== null) output.link = clean.link;
      if (item.watchedAt !== null) output.watchedAt = toNativeDate(item.watchedAt);
      return output;
    }),
    events: [...events].sort((a, b) => a.date - b.date).map((event) => {
      if (!UUID.test(event.id) || !UUID.test(event.itemID) || !ACTIONS.has(event.action) ||
          !Number.isFinite(event.date)) throw new Error("Local activity data is invalid.");
      return { id: event.id.toLowerCase(), itemID: event.itemID.toLowerCase(),
        action: event.action, date: toNativeDate(event.date) };
    }),
    webExtension: { schemaVersion: 1, favoritePlatformIDs: [...favorites].sort(), ...(preferences === null ? {} : { discoveryPreferences: validatePreferences(preferences) }), ...(customPlatforms.length ? { customPlatforms: validateCustomPlatforms(customPlatforms) } : {}) }
  };
  const text = JSON.stringify(backup, null, 2);
  if (new TextEncoder().encode(text).byteLength > MAX_BACKUP_BYTES) {
    throw new Error("This backup exceeds the supported 8 MiB size.");
  }
  parseLibraryBackup(text);
  return text;
}

export function previewLibraryImport(backup, existingItems, existingEvents, existingFavorites = new Set(), existingPreferences = null, existingCustomPlatforms = []) {
  const existingIDs = new Set(existingItems.map((item) => item.id.toLowerCase()));
  const newItems = backup.items.filter((item) => !existingIDs.has(item.id));
  const newIDs = new Set(newItems.map((item) => item.id));
  const existingEventIDs = new Set(existingEvents.map((event) => event.id.toLowerCase()));
  const newEvents = backup.events.filter((event) => newIDs.has(event.itemID) &&
    !existingEventIDs.has(event.id));
  const newFavorites = backup.favoritePlatformIDs.filter((id) => !existingFavorites.has(id));
  const newPreferences = existingPreferences === null && backup.preferences != null ? validatePreferences(backup.preferences) : null;
  const newCustomPlatforms = planCustomImport(backup.customPlatforms ?? [], existingCustomPlatforms);
  return { newItems, newEvents, newFavorites, newPreferences, newCustomPlatforms };
}

export const MAX_LIBRARY_BACKUP_BYTES = MAX_BACKUP_BYTES;
