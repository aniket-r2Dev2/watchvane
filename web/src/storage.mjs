import { previewLibraryImport, validateLibraryFields } from "./library.mjs";
import { validatePreferences } from "./preferences.mjs";
import { validateCustomPlatform, validateCustomPlatforms } from "./custom-platforms.mjs";

const DB_NAME = "watchvane-web";
const DB_VERSION = 4;
const CUSTOM = "customPlatforms";
const PREFERENCES = "preferences";
const DISCOVERY_KEY = "discovery";
const FAVORITES = "favorites";
const ITEMS = "libraryItems";
const EVENTS = "libraryEvents";
const newID = () => globalThis.crypto.randomUUID().toLowerCase();

export function openWatchvaneDB(indexedDB = globalThis.indexedDB) {
  return new Promise((resolve, reject) => {
    if (!indexedDB) { reject(new Error("Local storage unavailable")); return; }
    const request = indexedDB.open(DB_NAME, DB_VERSION);
    let abandoned = false;
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(FAVORITES)) db.createObjectStore(FAVORITES);
      if (!db.objectStoreNames.contains(ITEMS)) db.createObjectStore(ITEMS, { keyPath: "id" });
      if (!db.objectStoreNames.contains(EVENTS)) db.createObjectStore(EVENTS, { keyPath: "id" });
      if (!db.objectStoreNames.contains(PREFERENCES)) db.createObjectStore(PREFERENCES);
      if (!db.objectStoreNames.contains(CUSTOM)) db.createObjectStore(CUSTOM, { keyPath: "id" });
    };
    request.onerror = () => reject(request.error ?? new Error("Could not open local storage"));
    request.onblocked = () => { abandoned = true; reject(new Error("Close other Watchvane tabs and reload to update local storage.")); };
    request.onsuccess = () => {
      const db = request.result;
      if (abandoned) { db.close(); return; }
      db.onversionchange = () => db.close();
      resolve(db);
    };
  });
}
function transaction(db, stores, mode, work) {
  return new Promise((resolve, reject) => {
    let result;
    let failure;
    let tx;
    try {
      tx = db.transaction(stores, mode);
      tx.oncomplete = () => resolve(result);
      tx.onabort = () => reject(failure ?? tx.error ?? new Error("Local data could not be saved."));
      tx.onerror = () => { failure ??= tx.error ?? new Error("Local data could not be saved."); };
      result = work(tx, (value) => { result = value; }, (error) => { failure = error; tx.abort(); });
    } catch (error) {
      // A synchronous exception after an earlier write must not commit a partial operation.
      failure = error;
      if (tx) {
        try { tx.abort(); } catch { reject(error); }
      } else reject(error);
    }
  });
}
export function readFavorites(db) {
  return new Promise((resolve, reject) => {
    try {
      const tx = db.transaction([FAVORITES], "readonly");
      const request = tx.objectStore(FAVORITES).getAllKeys();
      tx.oncomplete = () => resolve(new Set(request.result.filter((key) => typeof key === "string")));
      tx.onabort = () => reject(tx.error ?? new Error("Could not read favorites."));
      tx.onerror = () => reject(tx.error ?? new Error("Could not read favorites."));
    } catch (error) { reject(error); }
  });
}
export function setFavorite(db, id, selected) {
  return transaction(db, [FAVORITES], "readwrite", (tx) => {
    const store = tx.objectStore(FAVORITES);
    if (selected) store.put(true, id); else store.delete(id);
    return undefined;
  });
}
export function readLibrary(db) {
  return new Promise((resolve, reject) => {
    try {
      const tx = db.transaction([ITEMS, EVENTS], "readonly");
      const items = tx.objectStore(ITEMS).getAll();
      const events = tx.objectStore(EVENTS).getAll();
      tx.oncomplete = () => resolve({ items: items.result, events: events.result });
      tx.onabort = () => reject(tx.error ?? new Error("Could not read your library."));
      tx.onerror = () => reject(tx.error ?? new Error("Could not read your library."));
    } catch (error) { reject(error); }
  });
}
export function savePreferences(db, preferences) {
  const clean = validatePreferences(preferences);
  return transaction(db, [PREFERENCES], "readwrite", tx => {
    tx.objectStore(PREFERENCES).put(clean, DISCOVERY_KEY);
    return clean;
  });
}
export function saveCustomPlatform(db, fields, id = null) {
  const clean = validateCustomPlatform({ ...fields, id: id ?? newID() });
  return transaction(db, [CUSTOM], "readwrite", (tx, setResult, fail) => {
    const store = tx.objectStore(CUSTOM), request = store.getAll();
    request.onsuccess = () => {
      try {
        const rows = validateCustomPlatforms(request.result);
        if (id !== null && !rows.some(row => row.id === clean.id)) throw new Error("This custom platform no longer exists.");
        const next = validateCustomPlatforms([...rows.filter(row => row.id !== clean.id), clean]);
        if (id === null) store.add(clean); else store.put(clean);
        setResult(next);
      } catch (error) { fail(error); }
    };
  });
}
export function deleteCustomPlatform(db, id) {
  return transaction(db, [CUSTOM], "readwrite", (tx, setResult, fail) => {
    const store = tx.objectStore(CUSTOM), request = store.getAll();
    request.onsuccess = () => {
      try {
        const rows = validateCustomPlatforms(request.result);
        if (!rows.some(row => row.id === id)) throw new Error("This custom platform no longer exists.");
        store.delete(id);
        setResult(rows.filter(row => row.id !== id));
      } catch (error) { fail(error); }
    };
  });
}
// One read transaction provides a consistent snapshot, including cross-tab writes.
export function readPersonalData(db) {
  return transaction(db, [FAVORITES, ITEMS, EVENTS, PREFERENCES, CUSTOM], "readonly", (tx, setResult, fail) => {
    const favorites = tx.objectStore(FAVORITES).getAllKeys();
    const items = tx.objectStore(ITEMS).getAll();
    const events = tx.objectStore(EVENTS).getAll();
    const prefs = tx.objectStore(PREFERENCES).get(DISCOVERY_KEY);
    const custom = tx.objectStore(CUSTOM).getAll();
    let remaining = 5;
    const done = () => {
      if (--remaining !== 0) return;
      try { setResult({ favorites: new Set(favorites.result.filter(key => typeof key === "string")),
        items: items.result, events: events.result, preferences: prefs.result === undefined ? null : validatePreferences(prefs.result), customPlatforms: validateCustomPlatforms(custom.result) }); }
      catch (error) { fail(error); }
    };
    prefs.onsuccess = done;
    custom.onsuccess = done;
    favorites.onsuccess = done;
    items.onsuccess = done;
    events.onsuccess = done;
  });
}

// Clear only Watchvane's current personal-data stores in one transaction.
// Other sites, exported files, the catalogue and native data are not affected.
export function clearPersonalData(db) {
  return transaction(db, [FAVORITES, ITEMS, EVENTS, PREFERENCES, CUSTOM], "readwrite", (tx) => {
    for (const name of [FAVORITES, ITEMS, EVENTS, PREFERENCES, CUSTOM]) tx.objectStore(name).clear();
  });
}
export function addLibraryItem(db, fields, now = Date.now()) {
  const clean = validateLibraryFields(fields);
  const item = { id: newID(), ...clean, createdAt: now, watchedAt: null };
  return transaction(db, [ITEMS], "readwrite", (tx) => {
    tx.objectStore(ITEMS).add(item);
    return item;
  });
}
// The read and add share a write transaction, so concurrent tabs cannot duplicate a source link.
export function addDiscoveredMovie(db, fields, now = Date.now()) {
  const clean = validateLibraryFields(fields);
  if (clean.kind !== "movie" || !/^https:\/\/www\.wikidata\.org\/wiki\/Q[1-9][0-9]{0,15}$/.test(clean.link ?? "")) throw new Error("Invalid Wikidata source.");
  return addDiscoveredItem(db, clean, now);
}
export function addDiscoveredShow(db, fields, now = Date.now()) {
  const clean = validateLibraryFields(fields);
  if (clean.kind !== "show" || !/^https:\/\/www\.tvmaze\.com\/shows\/[1-9]\d*$/.test(clean.link ?? "")) throw new Error("Invalid TVmaze source.");
  return addDiscoveredItem(db, clean, now);
}
function addDiscoveredItem(db, clean, now) {
  return transaction(db, [ITEMS], "readwrite", (tx, setResult, fail) => {
    const store = tx.objectStore(ITEMS);
    const request = store.getAll();
    request.onsuccess = () => {
      try {
        const existing = request.result.find(item => item.kind === clean.kind && item.link === clean.link);
        if (existing) { setResult(existing); return; }
        const item = { id: newID(), ...clean, createdAt: now, watchedAt: null };
        store.add(item);
        setResult(item);
      } catch (error) { fail(error); }
    };
  });
}
export function updateLibraryItem(db, id, fields) {
  const clean = validateLibraryFields(fields);
  return transaction(db, [ITEMS], "readwrite", (tx, setResult, fail) => {
    const store = tx.objectStore(ITEMS);
    const request = store.get(id);
    request.onsuccess = () => {
      if (!request.result) { fail(new Error("This saved entry no longer exists.")); return; }
      const item = { ...request.result, ...clean };
      store.put(item);
      setResult(item);
    };
    return undefined;
  });
}
export function toggleWatched(db, id, now = Date.now()) {
  return transaction(db, [ITEMS, EVENTS], "readwrite", (tx, setResult, fail) => {
    const store = tx.objectStore(ITEMS);
    const request = store.get(id);
    request.onsuccess = () => {
      const item = request.result;
      if (!item || item.kind === "bookmark") { fail(new Error("This entry cannot have a watched status.")); return; }
      const watched = item.watchedAt === null;
      const updated = { ...item, watchedAt: watched ? now : null };
      store.put(updated);
      tx.objectStore(EVENTS).add({ id: newID(), itemID: id, action: watched ? "markedWatched" : "markedUnwatched", date: now });
      setResult(updated);
    };
    return undefined;
  });
}
export function recordLinkRequest(db, id, now = Date.now()) {
  return transaction(db, [ITEMS, EVENTS], "readwrite", (tx, setResult, fail) => {
    const request = tx.objectStore(ITEMS).get(id);
    request.onsuccess = () => {
      const item = request.result;
      if (!item || !item.link) { fail(new Error("This entry has no valid saved link.")); return; }
      tx.objectStore(EVENTS).add({ id: newID(), itemID: id, action: "openedLink", date: now });
      setResult(true);
    };
    return undefined;
  });
}
export function deleteLibraryItem(db, id) {
  return transaction(db, [ITEMS, EVENTS], "readwrite", (tx) => {
    const store = tx.objectStore(EVENTS);
    const request = store.getAll();
    request.onsuccess = () => {
      for (const event of request.result) if (event.itemID === id) store.delete(event.id);
      tx.objectStore(ITEMS).delete(id);
    };
    return undefined;
  });
}
export function clearLibraryHistory(db) {
  return transaction(db, [EVENTS], "readwrite", (tx) => {
    tx.objectStore(EVENTS).clear();
    return undefined;
  });
}
export function importLibraryBackup(db, backup) {
  return new Promise((resolve, reject) => {
    let tx;
    let failure;
    let result;
    try {
      tx = db.transaction([ITEMS, EVENTS, FAVORITES, PREFERENCES, CUSTOM], "readwrite");
      tx.oncomplete = () => resolve(result);
      tx.onabort = () => reject(failure ?? tx.error ?? new Error("The backup could not be restored."));
      tx.onerror = () => { failure ??= tx.error ?? new Error("The backup could not be restored."); };
      const itemRequest = tx.objectStore(ITEMS).getAll();
      const eventRequest = tx.objectStore(EVENTS).getAll();
      const favoriteRequest = tx.objectStore(FAVORITES).getAllKeys();
      const preferenceRequest = tx.objectStore(PREFERENCES).get(DISCOVERY_KEY);
      const customRequest = tx.objectStore(CUSTOM).getAll();
      let remaining = 5;
      const apply = () => {
        if (--remaining !== 0) return;
        try {
          const existingFavorites = new Set(favoriteRequest.result.filter((key) => typeof key === "string"));
          const plan = previewLibraryImport(backup, itemRequest.result, eventRequest.result, existingFavorites, preferenceRequest.result ?? null, customRequest.result);
          const itemStore = tx.objectStore(ITEMS);
          const eventStore = tx.objectStore(EVENTS);
          const favoriteStore = tx.objectStore(FAVORITES);
          for (const item of plan.newItems) itemStore.add(item);
          for (const event of plan.newEvents) eventStore.add(event);
          for (const id of plan.newFavorites) favoriteStore.put(true, id);
          if (plan.newPreferences !== null) tx.objectStore(PREFERENCES).put(plan.newPreferences, DISCOVERY_KEY);
          for (const row of plan.newCustomPlatforms) tx.objectStore(CUSTOM).add(row);
          result = { items: plan.newItems.length, events: plan.newEvents.length, favorites: plan.newFavorites.length, preferences: plan.newPreferences !== null, customPlatforms: plan.newCustomPlatforms.length };
        } catch (error) {
          failure = error;
          tx.abort();
        }
      };
      itemRequest.onsuccess = apply;
      eventRequest.onsuccess = apply;
      favoriteRequest.onsuccess = apply;
      preferenceRequest.onsuccess = apply;
      customRequest.onsuccess = apply;
    } catch (error) { reject(error); }
  });
}
