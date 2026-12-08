// Rank current, explicitly fetched TVmaze results. No network or storage access.
const normalize = value => typeof value === "string" ? value.trim().normalize("NFD").replace(/\p{M}/gu, "").toLocaleLowerCase("en-US") : "";
const preferred = values => new Set((Array.isArray(values) ? values : []).map(normalize).filter(Boolean));
export function rankShows(candidates, preferences, library = [], limit = 20) {
  const genres = preferred(preferences?.genres), languages = preferred(preferences?.languages);
  if ((!genres.size && !languages.size) || !Number.isSafeInteger(limit) || limit <= 0) return [];
  const savedLinks = new Set(library.filter(item => item?.kind === "show").map(item => item.link));
  const seen = new Set(), ranked = [];
  for (const [index, show] of candidates.entries()) {
    if (!Number.isSafeInteger(show?.id) || show.id <= 0 || typeof show.title !== "string" ||
        !show.title.trim() || show.link !== "https://www.tvmaze.com/shows/" + show.id ||
        savedLinks.has(show.link) || seen.has(show.id)) continue;
    seen.add(show.id);
    const matched = new Map();
    for (const genre of Array.isArray(show.genres) ? show.genres : []) {
      const key = normalize(genre);
      if (genres.has(key) && !matched.has(key)) matched.set(key, genre);
    }
    const language = languages.has(normalize(show.language)) ? show.language : null;
    const score = matched.size * 3 + (language ? 2 : 0);
    if (!score) continue;
    const reasons = [...matched.values()].sort((a,b)=>a.localeCompare(b,"en-US")).map(genre => "Genre: " + genre);
    if (language) reasons.push("Language: " + language);
    ranked.push({ show, score, reasons, index });
  }
  return ranked.sort((a,b)=>b.score-a.score || a.index-b.index).slice(0,Math.min(100,limit))
    .map(({show,score,reasons})=>({show,score,reasons}));
}
