import { CATEGORIES, displayText, filterPlatforms, validateCatalogue } from "./catalogue.mjs";
import { createShowSearch, filterShows } from "./discovery.mjs";
import { createMovieSearch } from "./movies.mjs";
import { rankShows } from "./recommendations.mjs";
import { parsePreferenceFields } from "./preferences.mjs";
import { COUNTRIES, localDate, createScheduleSearch } from "./schedule.mjs";
import { createLibraryBackup, parseLibraryBackup, previewLibraryImport } from "./library.mjs";
import {
  addDiscoveredMovie, addDiscoveredShow, addLibraryItem, clearLibraryHistory, clearPersonalData, deleteLibraryItem, importLibraryBackup,
  openWatchvaneDB, readFavorites, readLibrary, readPersonalData, recordLinkRequest, setFavorite,
  toggleWatched, updateLibraryItem, savePreferences, saveCustomPlatform, deleteCustomPlatform
} from "./storage.mjs";

const $ = (id) => document.getElementById(id);
const els = Object.fromEntries([
  "directory", "library", "settings", "privacy", "page-title", "page-description", "search", "category", "region",
  "storage-status", "catalogue-error", "results-title", "count", "platforms", "empty",
  "library-status", "library-error", "library-search", "library-items", "library-history",
  "library-toolbar", "library-empty", "stat-watchlist", "stat-watched", "stat-bookmarks", "stat-activity",
  "entry-dialog", "entry-form", "entry-title", "entry-kind", "entry-link", "entry-error",
  "entry-dialog-title", "backup-file", "import-dialog", "import-summary", "import-error", "confirm-import",
  "custom-status", "custom-error", "settings-status", "settings-error", "storage-details", "reset-dialog", "reset-confirmation", "reset-error", "confirm-reset"
].map((id) => [id, $(id)]));

let platforms = [];
let favorites = new Set();
let libraryItems = [];
let libraryEvents = [];
let db = null;
let loaded = false;
let route = "home";
let libraryTab = "watchlist";
let editingID = null;
let pendingBackup = null;
let saving = false;
const searchShows = createShowSearch();
let showResults = [], showController = null, showSaving = false;
let personalized = false;
let savedPreferences = null, preferencesSaving = false;
let customPlatforms = [], customEditing = null, customSaving = false;
const searchMovies = createMovieSearch();
let movieResults = [], movieController = null, movieSaving = false;
const loadSchedule = createScheduleSearch();
let scheduleRows = [], scheduleController = null, scheduleSaving = false, scheduleLimit = 40;

function notice(id, message) {
  els[id].textContent = message;
  els[id].hidden = !message;
}
function option(value, label) {
  const node = document.createElement("option");
  node.value = value;
  node.textContent = label;
  return node;
}
function textNode(tag, content, className) {
  const node = document.createElement(tag);
  node.textContent = displayText(String(content));
  if (className) node.className = className;
  return node;
}
function dateLabel(value) {
  if (!Number.isFinite(value)) return "";
  return new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(new Date(value));
}
function makeButton(label, className, action) {
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = label;
  if (className) button.className = className;
  button.addEventListener("click", action);
  return button;
}

function renderDirectory(focusId = null) {
  if (!loaded || !platforms.length) return;
  const items = filterPlatforms(platforms, {
    query: els.search.value, category: els.category.value, region: els.region.value,
    favoritesOnly: route === "favorites", favorites
  });
  els.count.textContent = items.length + (items.length === 1 ? " platform" : " platforms");
  els.empty.hidden = items.length > 0;
  els.empty.textContent = route === "favorites" && favorites.size === 0
    ? "No favorites yet. Save a platform from Home." : "No matching platforms. Try another search or filter.";
  const fragment = document.createDocumentFragment();
  for (const entry of items) {
    const card = document.createElement("article");
    card.className = "platform-card";
    const top = document.createElement("div");
    top.className = "card-top";
    const glyph = textNode("span", [...entry.name][0].toUpperCase(), "glyph");
    glyph.setAttribute("aria-hidden", "true");
    const favorite = document.createElement("button");
    favorite.type = "button";
    favorite.className = "favorite";
    favorite.dataset.id = entry.id;
    const selected = favorites.has(entry.id);
    favorite.textContent = selected ? "★" : "☆";
    favorite.setAttribute("aria-label", displayText("Favorite " + entry.name));
    favorite.setAttribute("aria-pressed", String(selected));
    favorite.disabled = !db || saving;
    favorite.addEventListener("click", () => toggleFavorite(entry.id));
    top.append(glyph, favorite);
    const label = textNode("h3", entry.name);
    const pricing = { subscription: "Subscription", mixed: "Mixed access", free: "Free access listed" }[entry.pricing];
    const meta = textNode("p", entry.categories.join(" · ") + " · " + pricing, "metadata");
    const link = textNode("a", "Open website", "open-link");
    link.href = entry.url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    link.setAttribute("aria-label", displayText("Open " + entry.name + " website in new tab"));
    card.append(top, label, meta, link);
    fragment.append(card);
  }
  els.platforms.replaceChildren(fragment);
  if (focusId) {
    const button = [...els.platforms.querySelectorAll("button")].find((node) => node.dataset.id === focusId);
    if (button && !button.disabled) button.focus();
    else els.search.focus();
  }
}
async function toggleFavorite(id) {
  if (!db || saving) return;
  saving = true;
  renderDirectory();
  try {
    await setFavorite(db, id, !favorites.has(id));
    favorites = await readFavorites(db);
    notice("storage-status", "");
  } catch {
    notice("storage-status", "Favorites could not be saved. Reload to check your stored favorites.");
  } finally {
    saving = false;
    renderDirectory(id);
  }
}

function renderLibrary() {
  if (!loaded) return;
  const watchlist = libraryItems.filter((item) => item.kind !== "bookmark" && item.watchedAt === null).length;
  const watched = libraryItems.filter((item) => item.kind !== "bookmark" && item.watchedAt !== null).length;
  const bookmarks = libraryItems.filter((item) => item.kind === "bookmark").length;
  els["stat-watchlist"].textContent = String(watchlist);
  els["stat-watched"].textContent = String(watched);
  els["stat-bookmarks"].textContent = String(bookmarks);
  els["stat-activity"].textContent = String(libraryEvents.length);
  for (const button of document.querySelectorAll("[data-library-tab]")) {
    button.setAttribute("aria-pressed", String(button.dataset.libraryTab === libraryTab));
  }
  const historyMode = libraryTab === "history";
  els["library-items"].hidden = historyMode;
  els["library-history"].hidden = !historyMode;
  els["library-toolbar"].hidden = historyMode;
  $("clear-history").disabled = !db || libraryEvents.length === 0;
  $("add-title").disabled = !db;
  $("export-backup").disabled = !db;
  els["backup-file"].disabled = !db;

  const query = els["library-search"].value.trim().toLocaleLowerCase();
  if (historyMode) {
    const byID = new Map(libraryItems.map((item) => [item.id, item]));
    const sorted = [...libraryEvents].sort((a, b) => b.date - a.date);
    const fragment = document.createDocumentFragment();
    for (const event of sorted) {
      const item = byID.get(event.itemID);
      const row = document.createElement("article");
      row.className = "history-entry";
      const title = textNode("strong", item?.title ?? "Saved title");
      const action = {
        markedWatched: "Marked watched",
        markedUnwatched: "Marked unwatched",
        openedLink: "Opened saved link"
      }[event.action] ?? "Activity";
      const timestamp = textNode("time", dateLabel(event.date));
    timestamp.dateTime = new Date(event.date).toISOString();
    row.append(title, textNode("span", action), timestamp);
      fragment.append(row);
    }
    els["library-history"].replaceChildren(fragment);
    els["library-empty"].hidden = sorted.length > 0;
    els["library-empty"].textContent = "No activity yet. Mark a title watched or open a saved link.";
    return;
  }

  const visible = libraryItems.filter((item) => {
    const matches = !query || item.title.toLocaleLowerCase().includes(query);
    if (!matches) return false;
    if (libraryTab === "watchlist") return item.kind !== "bookmark" && item.watchedAt === null;
    if (libraryTab === "watched") return item.kind !== "bookmark" && item.watchedAt !== null;
    return item.kind === "bookmark";
  }).sort((a, b) => b.createdAt - a.createdAt);

  const fragment = document.createDocumentFragment();
  for (const item of visible) {
    const card = document.createElement("article");
    card.className = "library-card";
    const head = document.createElement("div");
    head.className = "library-card-head";
    const kindLabel = { movie: "Movie", show: "TV show", bookmark: "Bookmark" }[item.kind];
    head.append(textNode("span", kindLabel, "kind-pill"));
    head.append(textNode("span", item.watchedAt === null && item.kind !== "bookmark" ? "To watch" :
      item.watchedAt !== null ? "Watched" : "Saved", "status-pill"));
    const title = textNode("h3", item.title);
    const meta = textNode("p", "Added " + dateLabel(item.createdAt), "library-meta");
    card.append(head, title, meta);
    if (item.link) {
      const link = textNode("a", "Open saved link", "open-link");
      link.href = item.link;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      link.setAttribute("aria-label", displayText("Open saved link for " + item.title));
      link.addEventListener("click", () => {
        if (!db) return;
        recordLinkRequest(db, item.id).then(refreshLibrary).catch((error) => notice("library-error", error.message));
      });
      card.append(link);
    }
    const actions = document.createElement("div");
    actions.className = "library-card-actions";
    if (item.kind !== "bookmark") {
      actions.append(makeButton(item.watchedAt === null ? "Mark watched" : "Mark unwatched", "quiet-button",
        () => changeWatched(item.id)));
    }
    actions.append(makeButton("Edit", "quiet-button", () => openEntryDialog(item)));
    actions.append(makeButton("Delete", "danger-button", () => removeEntry(item)));
    card.append(actions);
    fragment.append(card);
  }
  els["library-items"].replaceChildren(fragment);
  els["library-empty"].hidden = visible.length > 0;
  els["library-empty"].textContent = libraryTab === "watchlist" && libraryItems.length === 0
    ? "Your watchlist is empty. Add a movie or show to get started."
    : libraryTab === "bookmarks" ? "No bookmarks yet. Save an official link for later."
      : "No matching saved titles.";
}
async function refreshLibrary() {
  if (!db) return;
  const result = await readLibrary(db);
  libraryItems = result.items;
  libraryEvents = result.events;
  renderLibrary();
}
async function changeWatched(id) {
  if (!db) return;
  try {
    await toggleWatched(db, id);
    await refreshLibrary();
    notice("library-status", "Watched status updated.");
    notice("library-error", "");
  } catch (error) { notice("library-error", error.message); }
}
async function removeEntry(item) {
  if (!db || !window.confirm("Delete this saved entry and its activity?")) return;
  try {
    await deleteLibraryItem(db, item.id);
    await refreshLibrary();
    notice("library-status", "Entry and related activity deleted.");
    notice("library-error", "");
  } catch (error) { notice("library-error", error.message); }
}
function openEntryDialog(item = null) {
  if (!db) return;
  editingID = item?.id ?? null;
  els["entry-form"].reset();
  els["entry-title"].value = item?.title ?? "";
  els["entry-kind"].value = item?.kind ?? "movie";
  els["entry-kind"].disabled = Boolean(item);
  els["entry-link"].value = item?.link ?? "";
  els["entry-dialog-title"].textContent = item ? "Edit saved title" : "Add to your library";
  notice("entry-error", "");
  els["entry-dialog"].showModal();
  els["entry-title"].focus();
}
async function saveEntry(event) {
  event.preventDefault();
  if (!db) return;
  const fields = { title: els["entry-title"].value, kind: els["entry-kind"].value, link: els["entry-link"].value };
  try {
    if (editingID) await updateLibraryItem(db, editingID, fields);
    else await addLibraryItem(db, fields);
    libraryTab = fields.kind === "bookmark" ? "bookmarks" : "watchlist";
    els["library-search"].value = "";
    els["entry-dialog"].close();
    await refreshLibrary();
    notice("library-status", editingID ? "Saved entry updated." : "Added to your library.");
    notice("library-error", "");
    editingID = null;
  } catch (error) { notice("entry-error", error.message); }
}
async function exportBackup(statusRoute = "library") {
  if (!db) return;
  try {
    const data = await readPersonalData(db);
    const text = createLibraryBackup(data.items, data.events, data.favorites, data.preferences, data.customPlatforms);
    const blob = new Blob([text], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement("a");
    anchor.href = url;
    anchor.download = "watchvane-backup-" + new Date().toISOString().slice(0, 10) + ".json";
    anchor.hidden = true;
    document.body.append(anchor);
    anchor.click();
    anchor.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    notice(statusRoute + "-status", "Backup exported. Keep the file somewhere private.");
    notice(statusRoute + "-error", "");
  } catch (error) { notice(statusRoute + "-error", error.message); }
}
async function previewBackup(file) {
  if (!db || !file) return;
  pendingBackup = null;
  notice("library-error", "");
  notice("import-error", "");
  try {
    if (file.size > 8 * 1024 * 1024) throw new Error("This backup exceeds the supported 8 MiB size.");
    const backup = parseLibraryBackup(await file.text());
    const current = await readPersonalData(db);
    const preview = previewLibraryImport(backup, current.items, current.events, current.favorites, current.preferences, current.customPlatforms);
    pendingBackup = backup;
    els["import-summary"].textContent =
      preview.newItems.length + " new entries, " + preview.newEvents.length + " activity entries and " +
      preview.newFavorites.length + " provider favorites will be added." + (preview.newPreferences !== null ? " Saved discovery preferences will be restored." : "") + (preview.newCustomPlatforms.length ? " " + preview.newCustomPlatforms.length + " custom platforms will be restored." : "") + " Existing data will not be overwritten.";
    els["confirm-import"].disabled = !preview.newItems.length && !preview.newFavorites.length && preview.newPreferences === null && !preview.newCustomPlatforms.length;
    els["import-dialog"].showModal();
  } catch (error) {
    notice("library-error", error.message);
  } finally { els["backup-file"].value = ""; }
}
async function applyBackup() {
  if (!db || !pendingBackup) return;
  els["confirm-import"].disabled = true;
  try {
    const result = await importLibraryBackup(db, pendingBackup);
    const current = await readPersonalData(db);
    favorites = current.favorites;
    savedPreferences = current.preferences;
    customPlatforms = current.customPlatforms;
    renderCustomPlatforms();
    syncPreferenceFields();
    await refreshLibrary();
    notice("library-status", "Restored " + result.items + " entries, " + result.events +
      " activity entries and " + result.favorites + " provider favorites." + (result.preferences ? " Discovery preferences restored." : "") + (result.customPlatforms ? " Restored " + result.customPlatforms + " custom platforms." : ""));
    notice("library-error", "");
    pendingBackup = null;
    els["import-dialog"].close();
  } catch (error) {
    notice("import-error", error.message);
    els["confirm-import"].disabled = false;
  }
}
async function clearHistory() {
  if (!db || !libraryEvents.length) return;
  if (!window.confirm("Clear all library activity? Watched status will be kept.")) return;
  try {
    await clearLibraryHistory(db);
    await refreshLibrary();
    notice("library-status", "Activity cleared. Watched status was kept.");
  } catch (error) { notice("library-error", error.message); }
}

function resetCustomForm() {
  customEditing = null;
  $("custom-form").reset();
  $("custom-save").textContent = "Add custom platform";
  $("custom-cancel").hidden = true;
}
function renderCustomPlatforms() {
  for (const id of ["custom-name","custom-url","custom-category","custom-save","custom-cancel"]) $(id).disabled = !db || saving || customSaving;
  const fragment = document.createDocumentFragment();
  for (const row of [...customPlatforms].sort((a,b)=>a.name.localeCompare(b.name) || a.id.localeCompare(b.id))) {
    const card = document.createElement("article");
    card.className = "settings-card custom-card";
    const link = textNode("a", "Open website", "open-link");
    link.href = row.url; link.target = "_blank"; link.rel = "noopener noreferrer";
    link.setAttribute("aria-label", displayText("Open custom website " + row.name));
    const edit = makeButton("Edit", "quiet-button", () => {
      customEditing = row.id;
      $("custom-name").value = row.name; $("custom-url").value = row.url; $("custom-category").value = row.category;
      $("custom-save").textContent = "Save custom platform"; $("custom-cancel").hidden = false;
      notice("custom-error", ""); $("custom-name").focus();
    });
    const remove = makeButton("Delete", "quiet-button", async () => {
      if (!db || saving || customSaving || !window.confirm("Delete this custom platform?")) return;
      customSaving = true; renderCustomPlatforms(); renderSettings();
      try {
        customPlatforms = await deleteCustomPlatform(db, row.id);
        if (customEditing === row.id) resetCustomForm();
        notice("custom-status", "Custom platform deleted."); notice("custom-error", "");
      } catch (error) { notice("custom-error", error.message); }
      finally { customSaving = false; renderCustomPlatforms(); renderSettings(); }
    });
    edit.disabled = remove.disabled = !db || saving || customSaving;
    edit.setAttribute("aria-label", displayText("Edit " + row.name));
    remove.setAttribute("aria-label", displayText("Delete " + row.name));
    const actions = document.createElement("div"); actions.className = "library-actions";
    actions.append(link, edit, remove);
    card.append(textNode("h3", row.name), textNode("p", row.category + " · User-added, unverified", "metadata"), textNode("p", new URL(row.url).hostname, "fine-print"), actions);
    fragment.append(card);
  }
  $("custom-results").replaceChildren(fragment);
  $("custom-empty").hidden = customPlatforms.length > 0;
  $("custom-count").textContent = customPlatforms.length + " of 50 custom platforms";
}
async function submitCustomPlatform(event) {
  event.preventDefault();
  if (!db || saving || customSaving) return;
  const fields = { name: $("custom-name").value, url: $("custom-url").value, category: $("custom-category").value };
  const editing = customEditing;
  customSaving = true; renderCustomPlatforms(); renderSettings();
  try {
    customPlatforms = await saveCustomPlatform(db, fields, editing);
    resetCustomForm();
    notice("custom-status", editing === null ? "Custom platform added." : "Custom platform updated.");
    notice("custom-error", "");
  } catch (error) { notice("custom-error", error.message); }
  finally { customSaving = false; renderCustomPlatforms(); renderSettings(); }
}
function syncPreferenceFields() {
  $("pref-genres").value = (savedPreferences?.genres ?? []).join(", ");
  $("pref-languages").value = (savedPreferences?.languages ?? []).join(", ");
}
async function submitPreferences(event) {
  event.preventDefault();
  if (!db || saving || preferencesSaving) return;
  preferencesSaving = true;
  renderSettings();
  try {
    const clean = parsePreferenceFields($("pref-genres").value, $("pref-languages").value);
    savedPreferences = await savePreferences(db, clean);
    syncPreferenceFields();
    notice("settings-status", "Discovery preferences saved on this device.");
    notice("settings-error", "");
  } catch (error) { notice("settings-error", error.message); }
  finally { preferencesSaving = false; renderSettings(); }
}
function renderSettings() {
  for (const id of ["pref-genres", "pref-languages", "pref-save"]) $(id).disabled = !db || saving || preferencesSaving;
  $("settings-export").disabled = !db || saving;
  $("reset-data").disabled = !db || saving || preferencesSaving || customSaving;
}
async function describeStorage() {
  if (!db) {
    els["storage-details"].textContent = "Local storage unavailable. Reload or check browser storage permissions.";
    return;
  }
  els["storage-details"].textContent = "Local storage available. Browser data can be cleared or evicted.";
  try {
    const persisted = await navigator.storage?.persisted?.();
    const estimate = await navigator.storage?.estimate?.();
    const parts = [persisted === true ? "Persistent storage granted by this browser."
      : persisted === false ? "Browser storage is not guaranteed to persist." : "Persistence status unavailable."];
    if (Number.isFinite(estimate?.usage) && Number.isFinite(estimate?.quota) && estimate.quota > 0) {
      const mb = (bytes) => (bytes / (1024 * 1024)).toLocaleString(undefined, { maximumFractionDigits: 2 });
      parts.push("Approximate site storage: " + mb(estimate.usage) + " MiB used of " + mb(estimate.quota) + " MiB quota.");
    }
    els["storage-details"].textContent = parts.join(" ");
  } catch {
    // Storage estimates are advisory and unsupported in some browser contexts.
  }
}
function openResetDialog() {
  if (!db || saving) return;
  els["reset-confirmation"].value = "";
  els["confirm-reset"].disabled = true;
  notice("reset-error", "");
  els["reset-dialog"].showModal();
  $("cancel-reset").focus();
}
async function resetPersonalData(event) {
  event.preventDefault();
  if (!db || saving || els["reset-confirmation"].value !== "DELETE") return;
  saving = true;
  els["confirm-reset"].disabled = true;
  $("cancel-reset").disabled = true;
  renderSettings();
  let committed = false;
  try {
    await clearPersonalData(db);
    committed = true;
    favorites = new Set();
    libraryItems = [];
    libraryEvents = [];
    savedPreferences = null;
    customPlatforms = [];
    resetCustomForm();
    renderCustomPlatforms();
    syncPreferenceFields();
    resetRecommendations();
    pendingBackup = null;
    editingID = null;
    libraryTab = "watchlist";
    for (const id of ["search", "category", "region", "library-search", "backup-file"]) els[id].value = "";
    for (const id of ["library-status", "library-error", "storage-status", "settings-error"]) notice(id, "");
    els["reset-dialog"].close();
    notice("settings-status", "Your local favorites, library, activity, preferences and custom platforms have been deleted.");
    await describeStorage();
  } catch {
    notice("reset-error", committed
      ? "Data was cleared, but the display could not update. Reload Watchvane."
      : "Could not clear local data. No partial deletion was committed. Reload and try again.");
  } finally {
    saving = false;
    $("cancel-reset").disabled = false;
    els["confirm-reset"].disabled = els["reset-confirmation"].value !== "DELETE";
    renderDirectory();
    renderLibrary();
    renderSettings();
    renderCustomPlatforms();
    if (committed) $("reset-data").focus();
  }
}

function resetRecommendations() {
  personalized = false;
  $("recommend-saved").checked = false;
  $("recommend-toggle").setAttribute("aria-pressed", "false");
  $("recommend-genre").replaceChildren(option("", "No preference"));
  $("recommend-language").replaceChildren(option("", "No preference"));
  $("recommend-status").textContent = "";
  $("recommend-panel").hidden = true;
}
function resetDiscovery() {
  resetRecommendations();
  showController?.abort();
  showController = null;
  showResults = [];
  $("show-query").value = "";
  $("show-genre").replaceChildren(option("", "All genres"));
  $("show-language").replaceChildren(option("", "All languages"));
  $("show-status").textContent = "Search for a TV show to get started.";
  $("show-results").replaceChildren();
  $("show-count").textContent = "";
}
function renderDiscovery() {
  const filtered = filterShows(showResults, $("show-genre").value, $("show-language").value);
  const useSaved = $("recommend-saved").checked;
  const preferences = useSaved ? (savedPreferences ?? { genres: [], languages: [] }) : { genres: [$("recommend-genre").value].filter(Boolean), languages: [$("recommend-language").value].filter(Boolean) };
  const hasPreference = preferences.genres.length > 0 || preferences.languages.length > 0;
  $("recommend-saved").disabled = !savedPreferences || !(savedPreferences.genres.length || savedPreferences.languages.length);
  $("recommend-genre").disabled = useSaved;
  $("recommend-language").disabled = useSaved;
  const ranked = personalized ? rankShows(filtered, preferences, libraryItems) : [];
  const visible = personalized ? ranked.map(item => item.show) : filtered;
  const reasons = new Map(ranked.map(item => [item.show.id, item.reasons]));
  $("recommend-panel").hidden = !showResults.length;
  $("recommend-status").textContent = !personalized ? "" :
    !hasPreference ? "Select a preferred genre or language to see matches." :
    visible.length ? "Ranked by your preferences. Saved and watched shows are excluded." :
      "No unsaved shows match these preferences and filters.";
  const fragment = document.createDocumentFragment();
  for (const show of visible) {
    const card = document.createElement("article");
    card.className = "platform-card show-card";
    const meta = [show.year, show.language, ...show.genres, show.rating === null ? "" : show.rating + "/10 on TVmaze"].filter(Boolean);
    const source = textNode("a", "View metadata on TVmaze", "open-link");
    source.href = show.link;
    source.target = "_blank";
    source.rel = "noopener noreferrer";
    const saved = libraryItems.some(item => item.kind === "show" && item.link === show.link);
    const button = makeButton(saved ? "Saved to library" : "Save to library", "quiet-button", async () => {
      if (!db || saving || showSaving) return;
      showSaving = true;
      renderDiscovery();
      try {
        await addDiscoveredShow(db, { title: show.title, kind: "show", link: show.link });
        await refreshLibrary();
        if (route === "discovery" && showResults.includes(show)) $("show-status").textContent = "Saved to your private library.";
      } catch { if (route === "discovery" && showResults.includes(show)) $("show-status").textContent = "Could not save this show. Try again."; }
      finally { showSaving = false; renderDiscovery(); }
    });
    button.disabled = !db || saving || showSaving || saved;
    card.append(textNode("h3", show.title), textNode("p", meta.join(" · ") || "TV show", "metadata"));
    if (reasons.has(show.id)) card.append(textNode("p", "Why this matches: " + reasons.get(show.id).join(" · "), "recommend-reason"));
    card.append(source, button);
    fragment.append(card);
  }
  $("show-results").replaceChildren(fragment);
  $("show-count").textContent = visible.length + (personalized ? " recommended shows" : " matching shows");
}
async function submitShowSearch(event) {
  event.preventDefault();
  showController?.abort();
  const controller = new AbortController();
  showController = controller;
  showResults = [];
  resetRecommendations();
  $("show-genre").replaceChildren(option("", "All genres"));
  $("show-language").replaceChildren(option("", "All languages"));
  renderDiscovery();
  $("show-status").textContent = "Searching TVmaze...";
  try {
    const result = await searchShows($("show-query").value, controller.signal);
    if (showController !== controller || route !== "discovery") return;
    showResults = result.shows;
    for (const genre of [...new Set(showResults.flatMap(s => s.genres))].sort()) {
      $("show-genre").append(option(genre, displayText(genre)));
      $("recommend-genre").append(option(genre, displayText(genre)));
    }
    for (const language of [...new Set(showResults.map(s => s.language).filter(Boolean))].sort()) {
      $("show-language").append(option(language, displayText(language)));
      $("recommend-language").append(option(language, displayText(language)));
    }
    $("show-status").textContent = showResults.length ? "Metadata fetched " + dateLabel(result.fetchedAt) + "." : "No shows found. Try a different title.";
    renderDiscovery();
  } catch (error) {
    if (showController === controller && route === "discovery") $("show-status").textContent = error.message;
  } finally { if (showController === controller) showController = null; }
}
function resetMovies() {
  movieController?.abort();
  movieController = null;
  movieResults = [];
  $("movie-query").value = "";
  $("movie-status").textContent = "Search for a movie to get started.";
  $("movie-results").replaceChildren();
  $("movie-submit").disabled = false;
}
function renderMovies() {
  const fragment = document.createDocumentFragment();
  for (const movie of movieResults) {
    const card = document.createElement("article");
    card.className = "platform-card show-card movie-card";
    const source = textNode("a", "View metadata on Wikidata", "open-link");
    source.href = movie.link;
    source.target = "_blank";
    source.rel = "noopener noreferrer";
    const saved = libraryItems.some(item => item.kind === "movie" && item.link === movie.link);
    const button = makeButton(saved ? "Saved to library" : "Save to library", "quiet-button", async () => {
      if (!db || saving || movieSaving) return;
      movieSaving = true; renderMovies();
      try {
        await addDiscoveredMovie(db, { title: movie.title, kind: "movie", link: movie.link });
        await refreshLibrary();
        if (route === "movies" && movieResults.includes(movie)) $("movie-status").textContent = "Saved to your private library.";
      } catch { if (route === "movies" && movieResults.includes(movie)) $("movie-status").textContent = "Could not save this movie. Try again."; }
      finally { movieSaving = false; renderMovies(); }
    });
    button.disabled = !db || saving || movieSaving || saved;
    card.append(textNode("h3", movie.title), textNode("p", movie.description || "Film metadata", "metadata"), source, button);
    fragment.append(card);
  }
  $("movie-results").replaceChildren(fragment);
}
async function submitMovieSearch(event) {
  event.preventDefault();
  if (movieController) return;
  const controller = new AbortController();
  movieController = controller;
  movieResults = []; renderMovies();
  $("movie-status").textContent = "Searching Wikidata...";
  $("movie-submit").disabled = true;
  try {
    const result = await searchMovies($("movie-query").value, controller.signal);
    if (movieController !== controller || route !== "movies") return;
    movieResults = result.films;
    $("movie-status").textContent = movieResults.length ? "Metadata fetched " + dateLabel(result.fetchedAt) + "." : "No verified films found. Try a different title.";
    renderMovies();
  } catch (error) { if (movieController === controller && route === "movies") $("movie-status").textContent = error.message; }
  finally { if (movieController === controller) { movieController = null; $("movie-submit").disabled = false; } }
}
function resetSchedule() {
  scheduleController?.abort();
  scheduleController = null;
  scheduleRows = []; scheduleLimit = 40;
  $("schedule-results").replaceChildren();
  $("schedule-count").textContent = "";
  $("schedule-more").hidden = true;
  $("schedule-submit").disabled = false;
  $("schedule-status").textContent = "Choose a date and load a schedule.";
}
function renderSchedule() {
  const fragment = document.createDocumentFragment();
  for (const episode of scheduleRows.slice(0, scheduleLimit)) {
    const card = document.createElement("article");
    card.className = "platform-card schedule-card";
    const time = episode.stamp === null ? episode.airdate + " · Time not listed" :
      new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(new Date(episode.stamp)) + " · Local time";
    const numbering = [episode.season === null ? "" : "Season " + episode.season, episode.number === null ? "" : "Episode " + episode.number].filter(Boolean).join(" · ");
    const link = textNode("a", "View show on TVmaze", "open-link");
    link.href = episode.link; link.target = "_blank"; link.rel = "noopener noreferrer";
    const saved = libraryItems.some(item => item.kind === "show" && item.link === episode.link);
    const button = makeButton(saved ? "Saved to library" : "Save to library", "quiet-button", async () => {
      if (!db || saving || scheduleSaving) return;
      scheduleSaving = true; renderSchedule();
      try {
        await addDiscoveredShow(db, { title: episode.title, kind: "show", link: episode.link });
        await refreshLibrary();
        if (route === "schedule" && scheduleRows.includes(episode)) $("schedule-status").textContent = "Saved show to your private library.";
      } catch {
        if (route === "schedule" && scheduleRows.includes(episode)) $("schedule-status").textContent = "Could not save this show. Try again.";
      } finally { scheduleSaving = false; renderSchedule(); }
    });
    button.disabled = !db || saving || scheduleSaving || saved;
    card.append(textNode("h3", episode.title), textNode("p", episode.episode), textNode("p", [numbering, episode.provider, time].filter(Boolean).join(" · "), "metadata"), link, button);
    fragment.append(card);
  }
  $("schedule-results").replaceChildren(fragment);
  $("schedule-more").hidden = scheduleLimit >= scheduleRows.length;
  $("schedule-count").textContent = scheduleRows.length ? "Showing " + Math.min(scheduleLimit, scheduleRows.length) + " of " + scheduleRows.length + " episodes" : "";
}
async function submitSchedule(event) {
  event.preventDefault();
  if (scheduleController) return;
  const controller = new AbortController();
  scheduleController = controller;
  const params = { date: $("schedule-date").value, mode: $("schedule-mode").value, country: $("schedule-country").value };
  scheduleRows = []; scheduleLimit = 40; renderSchedule();
  $("schedule-submit").disabled = true;
  $("schedule-status").textContent = "Loading TVmaze schedule...";
  try {
    const result = await loadSchedule(params, controller.signal);
    if (scheduleController !== controller || route !== "schedule") return;
    scheduleRows = result.episodes;
    $("schedule-status").textContent = (scheduleRows.length ? "Schedule for " + params.date + ". " : "No listed episodes for " + params.date + ". ") + "Metadata fetched " + dateLabel(result.fetchedAt) + ".";
    renderSchedule();
  } catch (error) {
    if (scheduleController === controller && route === "schedule") $("schedule-status").textContent = error.message;
  } finally { if (scheduleController === controller) { scheduleController = null; $("schedule-submit").disabled = false; } }
}
function navigate() {
  const hash = location.hash.slice(1);
  const previousRoute = route;
  route = ["library", "favorites", "privacy", "settings", "discovery", "movies", "schedule", "custom"].includes(hash) ? hash : "home";
  if (previousRoute === "discovery" && route !== "discovery") resetDiscovery();
  if (previousRoute === "movies" && route !== "movies") resetMovies();
  $("discovery").hidden = route !== "discovery";
  $("movies").hidden = route !== "movies";
  if (previousRoute === "schedule" && route !== "schedule") resetSchedule();
  $("schedule").hidden = route !== "schedule";
  if (previousRoute === "custom" && route !== "custom") { resetCustomForm(); notice("custom-error", ""); notice("custom-status", ""); }
  $("custom").hidden = route !== "custom";
  for (const link of document.querySelectorAll("[data-route]")) {
    if (link.dataset.route === (route === "movies" ? "discovery" : route)) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  }
  els.directory.hidden = !["home", "favorites"].includes(route);
  els.library.hidden = route !== "library";
  els.privacy.hidden = route !== "privacy";
  els.settings.hidden = route !== "settings";
  if (route === "favorites") {
    els["page-title"].textContent = "Your favorites.";
    els["page-description"].textContent = "Your saved streaming platforms on this device.";
    els["results-title"].textContent = "Saved platforms";
  } else {
    els["page-title"].textContent = "Your entertainment.";
    els["page-description"].textContent = "Explore official streaming platforms and keep your favorites close.";
    els["results-title"].textContent = "Platforms";
  }
  document.title = route === "custom" ? "Watchvane | My platforms" : route === "schedule" ? "Watchvane | TV schedules" : route === "movies" ? "Watchvane | Discover movies" : route === "discovery" ? "Watchvane | Discover TV" : route === "settings" ? "Watchvane | Settings" : route === "privacy" ? "Watchvane | Privacy" :
    route === "library" ? "Watchvane | My library" :
      route === "favorites" ? "Watchvane | Favorites" : "Watchvane | Your entertainment";
  renderDirectory();
  renderLibrary();
  renderSettings();
  renderCustomPlatforms();
  if (route === "settings" && loaded) void describeStorage();
}

async function init() {
  for (const category of CATEGORIES) $("custom-category").append(option(category, category));
  $("custom-form").addEventListener("submit", submitCustomPlatform);
  $("custom-cancel").addEventListener("click", () => { resetCustomForm(); notice("custom-error", ""); });
  $("schedule-date").value = localDate();
  const countryNames = new Intl.DisplayNames(["en"], { type: "region" });
  for (const country of COUNTRIES) $("schedule-country").append(option(country, countryNames.of(country)));
  $("schedule-country").value = "IN";
  $("schedule-mode").addEventListener("change", () => { $("schedule-country").disabled = $("schedule-mode").value === "global"; });
  $("schedule-form").addEventListener("submit", submitSchedule);
  $("schedule-more").addEventListener("click", () => { scheduleLimit += 40; renderSchedule(); });
  navigate();
  window.addEventListener("hashchange", navigate);
  $("show-form").addEventListener("submit", submitShowSearch);
  $("movie-form").addEventListener("submit", submitMovieSearch);
  $("show-genre").addEventListener("change", renderDiscovery);
  $("show-language").addEventListener("change", renderDiscovery);
  $("recommend-saved").addEventListener("change", renderDiscovery);
  $("preferences-form").addEventListener("submit", submitPreferences);
  $("recommend-genre").addEventListener("change", renderDiscovery);
  $("recommend-language").addEventListener("change", renderDiscovery);
  $("recommend-toggle").addEventListener("click", () => {
    personalized = !personalized;
    $("recommend-toggle").setAttribute("aria-pressed", String(personalized));
    renderDiscovery();
  });
  for (const element of [els.search, els.category, els.region]) {
    element.addEventListener(element === els.search ? "input" : "change", renderDirectory);
  }
  els["library-search"].addEventListener("input", renderLibrary);
  for (const button of document.querySelectorAll("[data-library-tab]")) {
    button.addEventListener("click", () => { libraryTab = button.dataset.libraryTab; renderLibrary(); });
  }
  $("add-title").addEventListener("click", () => openEntryDialog());
  $("cancel-entry").addEventListener("click", () => els["entry-dialog"].close());
  els["entry-form"].addEventListener("submit", saveEntry);
  els["entry-kind"].addEventListener("change", () => {
    els["entry-link"].placeholder = els["entry-kind"].value === "bookmark" ? "https://... (required)" : "https://...";
  });
  $("export-backup").addEventListener("click", () => exportBackup());
  $("settings-export").addEventListener("click", () => exportBackup("settings"));
  $("reset-data").addEventListener("click", openResetDialog);
  $("cancel-reset").addEventListener("click", () => els["reset-dialog"].close());
  els["reset-confirmation"].addEventListener("input", () => { els["confirm-reset"].disabled = saving || els["reset-confirmation"].value !== "DELETE"; });
  els["reset-dialog"].addEventListener("cancel", (event) => { if (saving) event.preventDefault(); });
  $("reset-form").addEventListener("submit", resetPersonalData);
  els["backup-file"].addEventListener("change", () => previewBackup(els["backup-file"].files?.[0]));
  $("cancel-import").addEventListener("click", () => { pendingBackup = null; els["import-dialog"].close(); });
  els["confirm-import"].addEventListener("click", applyBackup);
  $("clear-history").addEventListener("click", clearHistory);

  const [catalogue, storage] = await Promise.allSettled([
    (async () => {
      const response = await fetch("./catalogue.json", { credentials: "omit", redirect: "error" });
      if (!response.ok) throw new Error("Catalogue unavailable");
      const data = await response.text();
      if (new TextEncoder().encode(data).length > 128 * 1024) throw new Error("Catalogue too large");
      return validateCatalogue(JSON.parse(data));
    })(),
    (async () => {
      const database = await openWatchvaneDB();
      try {
        const data = await readPersonalData(database);
        return { database, data };
      } catch (error) { database.close(); throw error; }
    })()
  ]);
  if (storage.status === "fulfilled") {
    db = storage.value.database;
    favorites = storage.value.data.favorites;
    libraryItems = storage.value.data.items;
    libraryEvents = storage.value.data.events;
    savedPreferences = storage.value.data.preferences;
    customPlatforms = storage.value.data.customPlatforms;
    syncPreferenceFields();
  } else {
    notice("storage-status", "Local favorites and library are unavailable in this browser. You can still browse platforms.");
    notice("library-status", "Local storage is unavailable. Library actions are disabled.");
  }
  if (catalogue.status === "fulfilled") {
    platforms = catalogue.value;
    const categories = [...new Set(platforms.flatMap((entry) => entry.categories))].sort();
    const regions = [...new Set(platforms.flatMap((entry) => entry.regions).filter((value) => value !== "*"))].sort();
    const names = new Intl.DisplayNames(["en"], { type: "region" });
    for (const category of categories) els.category.append(option(category, displayText(category)));
    for (const region of regions) els.region.append(option(region, displayText(names.of(region) ?? region)));
  } else {
    notice("catalogue-error", "The platform catalogue could not be loaded. Reload to try again.");
    els.count.textContent = "Catalogue unavailable";
  }
  loaded = true;
  renderCustomPlatforms();
  renderSchedule();
  renderMovies();
  renderDiscovery();
  renderDirectory();
  renderLibrary();
  renderSettings();
  if (route === "settings") void describeStorage();
}
init().catch(() => {
  notice("catalogue-error", "Watchvane could not start. Reload to try again.");
  els.count.textContent = "Unavailable";
});
