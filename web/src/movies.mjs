const origin = "https://www.wikidata.org";
const validID = id => typeof id === "string" && /^Q[1-9][0-9]{0,15}$/.test(id);
const clean = (value, max) => typeof value === "string" && value.trim().length <= max && !/[\u0000-\u001f\u007f]/u.test(value) ? value.trim() : "";
function check(data) {
  if (data?.error) throw new Error(["maxlag", "readonly", "ratelimited"].includes(data.error.code) ? "Wikidata is temporarily busy. Try again later." : "Wikidata returned an API error.");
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
export function createMovieSearch({ fetcher = globalThis.fetch, now = Date.now, background = false } = {}) {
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
    const timeout = setTimeout(cancel, 25000);
    async function request(params) {
      const url = new URL("/w/api.php", origin);
      url.search = new URLSearchParams({ ...params, format: "json", origin: "*", ...(background ? { maxlag: "5" } : {}) });
      const response = await fetcher(url, { credentials: "omit", redirect: "error", referrerPolicy: "no-referrer", signal: controller.signal,
        headers: { "Api-User-Agent": "Watchvane web (https://github.com/aniket-r2Dev2/watchvane)" } });
      const retry = response.headers.get("Retry-After");
      const cooldown = () => { next = Math.max(next, now() + Math.max(60, retry && /^\d+$/.test(retry) ? Number(retry) : 60) * 1000); };
      if (response.status === 429 || response.status === 503) { cooldown(); throw new Error("Wikidata is temporarily busy. Try again later."); }
      if (!response.ok) throw new Error("Wikidata is unavailable.");
      const data = await boundedJSON(response);
      if (["maxlag", "readonly", "ratelimited"].includes(data?.error?.code)) cooldown();
      check(data);
      if (controller.signal.aborted) throw new DOMException("Cancelled", "AbortError");
      return data;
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
