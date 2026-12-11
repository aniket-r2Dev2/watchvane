const origin = "https://www.wikidata.org";
const validID = id => typeof id === "string" && /^Q[1-9][0-9]{0,15}$/.test(id);
const clean = (value, max) => typeof value === "string" && value.trim().length <= max && !/[\u0000-\u001f\u007f]/u.test(value) ? value.trim() : "";
class BusyError extends Error {
  constructor(code, delay) {
    super("Wikidata is temporarily busy (" + code + "). Try again later.");
    this.code = code;
    this.delay = delay;
  }
}
function retryDelay(header, now, fallback) {
  if (!header) return fallback;
  if (/^\d+$/.test(header)) return Math.max(5, Number(header));
  const date = Date.parse(header);
  return Number.isFinite(date) ? Math.max(5, Math.ceil((date - now) / 1000)) : fallback;
}
function check(data, header = null, now = Date.now()) {
  if (!data?.error) return;
  const code = data.error.code;
  if (code === "maxlag" || code === "readonly" || code === "ratelimited") {
    const lag = data.error.lag;
    const fallback = code === "maxlag" ? Math.max(10, typeof lag === "number" && Number.isFinite(lag) ? Math.ceil(lag) : 0) : 60;
    throw new BusyError(code, Math.max(retryDelay(header, now, fallback), code === "maxlag" && typeof lag === "number" && Number.isFinite(lag) ? Math.ceil(lag) : 0));
  }
  throw new Error("Wikidata returned an API error.");
}
function sleepSeconds(seconds, signal) {
  return new Promise((resolve, reject) => {
    const cancel = () => { clearTimeout(timer); signal.removeEventListener("abort", cancel); reject(new DOMException("Cancelled", "AbortError")); };
    if (signal.aborted) { reject(new DOMException("Cancelled", "AbortError")); return; }
    const timer = setTimeout(() => { signal.removeEventListener("abort", cancel); resolve(); }, seconds * 1000);
    signal.addEventListener("abort", cancel, { once: true });
  });
}
export function candidates(data) {
  check(data);
  if (!Array.isArray(data?.search) || data.search.length > 15) throw new Error("Invalid search response.");
  const seen = new Set();
  return data.search.flatMap(row => {
    const title = clean(row?.label, 200);
    if (!validID(row?.id) || !title || seen.has(row.id)) return [];
    seen.add(row.id);
    return [{ id: row.id, title, description: clean(row.description, 300) }];
  });
}
export function films(data, rows) {
  check(data);
  if (!data?.entities || typeof data.entities !== "object" || Array.isArray(data.entities)) throw new Error("Invalid entity response.");
  return rows.filter(row => {
    const claims = data.entities[row.id]?.claims?.P31;
    return validID(row.id) && Array.isArray(claims) && claims.some(c => c?.rank !== "deprecated" && c?.mainsnak?.datavalue?.value?.id === "Q11424");
  }).map(row => ({ ...row, link: origin + "/wiki/" + row.id }));
}
async function boundedJSON(response) {
  const reader = response.body?.getReader();
  if (!reader) throw new Error("Wikidata response unavailable.");
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let size = 0, text = "";
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 4 * 1024 * 1024) throw new Error("Wikidata response too large.");
      text += decoder.decode(value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } finally { await reader.cancel().catch(() => {}); reader.releaseLock(); }
}
export function createMovieSearch({ fetcher = globalThis.fetch, now = Date.now, background = false, sleep = sleepSeconds } = {}) {
  const cache = new Map();
  let next = 0, active = false;
  return async (value, signal) => {
    const query = clean(value, 100);
    if (query.length < 2) throw new Error("Enter a movie title of 2 to 100 characters.");
    if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
    const key = query.toLowerCase(), cached = cache.get(key);
    if (cached && now() - cached.fetchedAt < 300000) return cached;
    if (active || now() < next) throw new Error("Please wait before searching again.");
    active = true; next = now() + 2000;
    const controller = new AbortController(), cancel = () => controller.abort();
    signal?.addEventListener("abort", cancel, { once: true });
    // Automated checks may wait through a sustained replication lag, but still
    // have a hard deadline. Interactive requests retain their 25-second limit.
    const timeout = setTimeout(cancel, background ? 600000 : 25000);
    let retries = 0, waited = 0;
    const delays = [30, 60, 120, 180];
    const sleepBudget = 420;
    async function requestOnce(params) {
      const url = new URL("/w/api.php", origin);
      url.search = new URLSearchParams({ ...params, format: "json", origin: "*", ...(background ? { maxlag: "5" } : {}) });
      if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
      const attemptTimeout = setTimeout(cancel, 25000);
      try {
        const response = await fetcher(url, { credentials: "omit", redirect: "error", referrerPolicy: "no-referrer", signal: controller.signal,
          headers: { "Api-User-Agent": "Watchvane web (https://github.com/aniket-r2Dev2/watchvane)" } });
        const retry = response.headers.get("Retry-After");
        if (response.status === 429 || response.status === 503) {
          await response.body?.cancel().catch(() => {});
          throw new BusyError("HTTP " + response.status, retryDelay(retry, now(), 60));
        }
        if (!response.ok) { await response.body?.cancel().catch(() => {}); throw new Error("Wikidata is unavailable."); }
        const data = await boundedJSON(response);
        check(data, retry, now());
        if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
        return data;
      } finally { clearTimeout(attemptTimeout); }
    }
    // Share the retry budget across search and entity validation. Never retry HTTP
    // failures, rate limits, unknown API errors or user-initiated requests.
    async function request(params) {
      while (true) {
        try { return await requestOnce(params); }
        catch (error) {
          if (!(error instanceof BusyError)) throw error;
          const wait = Math.max(error.delay, delays[retries] ?? 0);
          if (controller.signal.aborted || !background || !["maxlag", "readonly"].includes(error.code) ||
              retries >= delays.length || wait > sleepBudget - waited) {
            next = Math.max(next, now() + Math.max(60, error.delay) * 1000);
            throw error;
          }
          retries++; waited += wait;
          await sleep(wait, controller.signal);
          if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
        }
      }
    }
    try {
      const rows = candidates(await request({ action: "wbsearchentities", search: query, language: "en", type: "item", limit: "15" }));
      const result = { films: rows.length ? films(await request({ action: "wbgetentities", ids: rows.map(row => row.id).join("|"), props: "claims" }), rows) : [], fetchedAt: now() };
      cache.delete(key); cache.set(key, result);
      if (cache.size > 20) cache.delete(cache.keys().next().value);
      return result;
    } catch (error) {
      if (signal?.aborted) throw new DOMException("Cancelled", "AbortError");
      if (controller.signal.aborted) throw new Error("Wikidata search timed out. Try again.");
      if (error instanceof TypeError || error instanceof SyntaxError) throw new Error("Wikidata search failed. Check your connection.");
      throw error;
    } finally { active = false; clearTimeout(timeout); signal?.removeEventListener("abort", cancel); }
  };
}
