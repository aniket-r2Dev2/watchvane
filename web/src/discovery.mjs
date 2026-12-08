// TVmaze metadata is licensed under CC BY-SA; credit is shown alongside results.
export const TVMAZE_ORIGIN = "https://api.tvmaze.com";
const MAX_BYTES = 1024 * 1024;
const clean = (value, max = 200) => typeof value === "string" && value.trim().length <= max &&
  !/[\u0000-\u001f\u007f]/u.test(value) ? value.trim() : "";
export function searchQuery(value) {
  const query = clean(value, 100);
  if (query.length < 2) throw new Error("Enter a show name of 2 to 100 characters.");
  return query;
}
export function parseShows(raw) {
  if (!Array.isArray(raw) || raw.length > 100) throw new Error("TVmaze returned an invalid response.");
  const seen = new Set(), results = [];
  for (const row of raw) {
    const show = row?.show;
    const id = show?.id, title = clean(show?.name);
    if (!Number.isSafeInteger(id) || id <= 0 || !title || seen.has(id)) continue;
    seen.add(id);
    const genres = Array.isArray(show.genres) ? [...new Set(show.genres.slice(0, 20).map(g => clean(g, 60)).filter(Boolean))] : [];
    const year = typeof show.premiered === "string" && /^\d{4}-\d{2}-\d{2}$/.test(show.premiered) ? show.premiered.slice(0, 4) : "";
    const language = clean(show.language, 60);
    const rating = typeof show.rating?.average === "number" && Number.isFinite(show.rating.average) &&
      show.rating.average >= 0 && show.rating.average <= 10 ? show.rating.average : null;
    results.push({ id, title, genres, year, language, rating, link: "https://www.tvmaze.com/shows/" + id });
    if (results.length === 25) break;
  }
  return results;
}
export function filterShows(shows, genre = "", language = "") {
  return shows.filter(s => (!genre || s.genres.includes(genre)) && (!language || s.language === language));
}
export async function readBounded(response, maxBytes = MAX_BYTES) {
  const reader = response.body?.getReader();
  if (!reader) throw new Error("TVmaze response is unavailable.");
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let bytes = 0, text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxBytes) throw new Error("TVmaze response is too large.");
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } finally { await reader.cancel().catch(() => {}); reader.releaseLock(); }
}
export function createShowSearch({ fetcher = globalThis.fetch, now = Date.now } = {}) {
  const cache = new Map();
  let nextRequest = 0;
  return async (value, signal) => {
    const query = searchQuery(value);
    if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
    const key = query.toLowerCase();
    const cached = cache.get(key);
    if (cached && now() - cached.fetchedAt < 5 * 60 * 1000) return cached;
    if (now() < nextRequest) throw new Error("Please wait a few seconds before searching again.");
    nextRequest = now() + 1000;
    const url = new URL("/search/shows", TVMAZE_ORIGIN);
    url.searchParams.set("q", query);
    const controller = new AbortController();
    const cancel = () => controller.abort();
    signal?.addEventListener("abort", cancel, { once: true });
    const timeout = setTimeout(cancel, 12000);
    try {
      const response = await fetcher(url, { credentials: "omit", redirect: "error", referrerPolicy: "no-referrer", signal: controller.signal });
      if (response.status === 429) {
        const retry = response.headers.get("Retry-After");
        const seconds = retry && /^\d+$/.test(retry) ? Number(retry) : 10;
        nextRequest = Math.max(nextRequest, now() + Math.min(300, Math.max(10, seconds)) * 1000);
        throw new Error("TVmaze is rate limiting requests. Try again later.");
      }
      if (!response.ok) throw new Error("TVmaze is unavailable. Try again later.");
      const result = { shows: parseShows(await readBounded(response)), fetchedAt: now() };
      if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
      cache.delete(key);
      cache.set(key, result);
      if (cache.size > 20) cache.delete(cache.keys().next().value);
      return result;
    } catch (error) {
      if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
      if (controller.signal.aborted) throw new Error("TVmaze search timed out. Try again.");
      if (error instanceof TypeError || error instanceof SyntaxError) throw new Error("TVmaze search failed. Check your connection and try again.");
      throw error;
    } finally { clearTimeout(timeout); signal?.removeEventListener("abort", cancel); }
  };
}
