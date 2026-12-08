import { TVMAZE_ORIGIN, readBounded } from "./discovery.mjs";
export const COUNTRIES = ["IN", "US", "GB", "CA", "AU", "NZ", "DE", "FR", "JP", "KR"];
const validID = n => Number.isSafeInteger(n) && n > 0;
const clean = (s, max = 200) => typeof s === "string" && s.trim().length <= max && !/[\u0000-\u001f\u007f]/u.test(s) ? s.trim() : "";
export function validDate(date) {
  if (typeof date !== "string" || !/^(19\d{2}|20\d{2}|2100)-\d{2}-\d{2}$/.test(date)) return false;
  const ms = Date.parse(date + "T00:00:00Z");
  return Number.isFinite(ms) && new Date(ms).toISOString().slice(0, 10) === date;
}
export function localDate(date = new Date()) {
  return [date.getFullYear(), String(date.getMonth()+1).padStart(2,"0"), String(date.getDate()).padStart(2,"0")].join("-");
}
export function scheduleURL({ date, mode, country }) {
  if (!validDate(date)) throw new Error("Choose a valid schedule date.");
  if (!["country", "local", "global"].includes(mode)) throw new Error("Choose a schedule type.");
  if (mode !== "global" && !COUNTRIES.includes(country)) throw new Error("Choose a supported country.");
  const url = new URL(mode === "country" ? "/schedule" : "/schedule/web", TVMAZE_ORIGIN);
  url.searchParams.set("date", date);
  url.searchParams.set("country", mode === "global" ? "" : country);
  return url;
}
export function parseSchedule(raw, mode, date) {
  if (!Array.isArray(raw) || raw.length > 5000) throw new Error("TVmaze returned an invalid schedule.");
  const seen = new Set(), rows = [];
  for (const ep of raw) {
    const show = mode === "country" ? ep?.show : ep?._embedded?.show;
    const title = clean(show?.name);
    if (!validID(ep?.id) || !validID(show?.id) || !title || seen.has(ep.id) || ep.airdate !== date) continue;
    seen.add(ep.id);
    const airdate = ep.airdate;
    // Global releases have no authoritative time. Do not use synthetic midnight stamps.
    const stamp = mode !== "global" && clean(ep.airtime, 5) && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(ep.airstamp ?? "") ? Date.parse(ep.airstamp) : NaN;
    const provider = clean(show.webChannel?.name, 100) || clean(show.network?.name, 100);
    rows.push({ id: ep.id, showID: show.id, title, episode: clean(ep.name) || "Untitled episode",
      season: Number.isSafeInteger(ep.season) && ep.season >= 0 ? ep.season : null,
      number: Number.isSafeInteger(ep.number) && ep.number >= 0 ? ep.number : null,
      airdate, stamp: Number.isFinite(stamp) ? stamp : null, provider,
      link: "https://www.tvmaze.com/shows/" + show.id });
  }
  return rows.sort((a,b) => (a.stamp ?? Infinity) - (b.stamp ?? Infinity) || a.title.localeCompare(b.title) || a.id - b.id);
}
export function createScheduleSearch({ fetcher = globalThis.fetch, now = Date.now } = {}) {
  const cache = new Map();
  let next = 0, active = false;
  return async (params, signal) => {
    const url = scheduleURL(params), key = url.href;
    if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
    const old = cache.get(key);
    if (old && now() - old.fetchedAt < 300000) return old;
    if (active || now() < next) throw new Error("Please wait before loading another schedule.");
    active = true; next = now() + 1000;
    const controller = new AbortController(), cancel = () => controller.abort();
    signal?.addEventListener("abort", cancel, { once: true });
    const timeout = setTimeout(cancel, 15000);
    try {
      const response = await fetcher(url, { credentials: "omit", redirect: "error", referrerPolicy: "no-referrer", signal: controller.signal });
      if (!response.ok) {
        await response.body?.cancel().catch(() => {});
        if (response.status === 429) {
          const header = response.headers.get("Retry-After");
          const delay = header && /^\d+$/.test(header) ? Number(header) : 60;
          next = Math.max(next, now() + Math.max(10, delay)*1000);
          throw new Error("TVmaze is rate limiting requests. Try again later.");
        }
        throw new Error("TVmaze schedule is unavailable. Try again later.");
      }
      const episodes = parseSchedule(await readBounded(response, 4*1024*1024), params.mode, params.date);
      if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
      const result = { episodes, fetchedAt: now() };
      cache.delete(key); cache.set(key, result);
      if (cache.size > 10) cache.delete(cache.keys().next().value);
      return result;
    } catch (error) {
      if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
      if (controller.signal.aborted) throw new Error("TVmaze schedule timed out. Try again.");
      if (error instanceof TypeError || error instanceof SyntaxError) throw new Error("TVmaze schedule failed. Check your connection.");
      throw error;
    } finally { active = false; clearTimeout(timeout); signal?.removeEventListener("abort", cancel); }
  };
}
