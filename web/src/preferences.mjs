// Only explicit user-entered choices; no inferred activity or network requests.
export function validatePreferences(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Invalid discovery preferences.");
  function list(entries) {
    if (!Array.isArray(entries) || entries.length > 20) throw new Error("Choose at most 20 preferences per category.");
    const seen = new Set(), result = [];
    for (const raw of entries) {
      if (typeof raw !== "string" || /[\u0000-\u001f\u007f]/u.test(raw)) throw new Error("Invalid preference.");
      const label = raw.trim().normalize("NFC");
      if (!label || label.length > 60 || label.includes(",")) throw new Error("Use preference names of 1 to 60 characters without commas.");
      const key = label.normalize("NFD").replace(/\p{M}/gu, "").toLocaleLowerCase("en-US");
      if (!key || seen.has(key)) throw new Error("Duplicate or invalid preference.");
      seen.add(key); result.push(label);
    }
    return result;
  }
  return { genres: list(value.genres), languages: list(value.languages) };
}
export function parsePreferenceFields(genres, languages) {
  const split = value => value.trim() ? value.split(",").map(s=>s.trim()) : [];
  return validatePreferences({ genres: split(genres), languages: split(languages) });
}
