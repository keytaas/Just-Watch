import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { fetch } from "@tauri-apps/plugin-http";
import { createStore, settings } from "./store";

listen<string>("anilist://token", (e) => settings.set({ anilistToken: e.payload }));

export const anilistLogin = (clientId: string) => invoke("anilist_login", { clientId });

export async function gql<T = any>(query: string, variables: Record<string, unknown> = {}): Promise<T> {
  const token = settings.get().anilistToken;
  const r = await fetch("https://graphql.anilist.co", {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ query, variables }),
  });
  const j = await r.json();
  if (j.errors?.length) {
    if (r.status === 401 || r.status === 400 && /token/i.test(j.errors[0].message)) settings.set({ anilistToken: "" });
    throw new Error(j.errors[0].message);
  }
  return j.data;
}

export interface Viewer { id: number; name: string; avatar: { large: string }; bannerImage?: string; statistics: { anime: { count: number; episodesWatched: number; minutesWatched: number; meanScore: number } } }

export const viewer = () =>
  gql<{ Viewer: Viewer }>(`query { Viewer { id name avatar { large } bannerImage statistics { anime { count episodesWatched minutesWatched meanScore } } } }`).then((d) => d.Viewer);

export interface ListEntry { id: number; progress: number; status: string; score: number; media: AniMedia }
export interface AniMedia { id: number; title: { romaji: string; english?: string; native?: string }; episodes?: number; coverImage: { large: string; color?: string }; bannerImage?: string; nextAiringEpisode?: { episode: number; timeUntilAiring: number }; format?: string; averageScore?: number; isAdult?: boolean }

const MEDIA = `id title { romaji english native } episodes coverImage { large color } bannerImage nextAiringEpisode { episode timeUntilAiring } format averageScore isAdult`;

export async function myList(userId: number, status = "CURRENT") {
  const d = await gql<{ MediaListCollection: { lists: { entries: ListEntry[] }[] } }>(
    `query($u:Int,$s:MediaListStatus){ MediaListCollection(userId:$u,type:ANIME,status:$s,sort:UPDATED_TIME_DESC){ lists { entries { id progress status score media { ${MEDIA} } } } } }`,
    { u: userId, s: status },
  );
  return d.MediaListCollection.lists.flatMap((l) => l.entries);
}

export type MediaKind = "ANIME" | "MANGA";

export async function searchAnime(q: string, type: MediaKind = "ANIME") {
  const d = await gql<{ Page: { media: (AniMedia & { chapters?: number })[] } }>(`query($q:String,$t:MediaType){ Page(perPage:8){ media(search:$q,type:$t){ ${MEDIA} chapters } } }`, { q, t: type });
  return d.Page.media;
}

export async function saveProgress(mediaId: number, progress: number, total?: number, wasCompleted = false) {
  const status = (total && progress >= total) || wasCompleted ? "COMPLETED" : "CURRENT";
  return gql(`mutation($m:Int,$p:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$m,progress:$p,status:$s){ id progress status } }`, { m: mediaId, p: progress, s: status });
}

/** Qué serie de AniList corresponde a cada título local (lo elige el usuario una vez). */
export const anilistLinks = createStore<Record<string, { id: number; title: string; episodes?: number }>>("jw.anilist.links2", {});

/** Temporada escrita en el título («S3», «Temporada 2», «2nd Season»…), o 0. */
const seasonIn = (t: string) => {
  const m = t.match(/(?:\bs|temporada|season)\s*(\d+)\b/i) || t.match(/\b(\d+)(?:st|nd|rd|th)\s+season/i);
  return m ? Number(m[1]) : 0;
};

/** Título limpio para buscar en AniList: sin idioma del doblaje ni etiquetas, y la temporada como «Season N». */
export function searchTitle(t: string) {
  const season = seasonIn(t);
  let s = t
    .replace(/\[[^\]]*\]|\([^)]*\)/g, " ")
    .replace(/\b(audio\s+)?(latino|castellano|español|espanol|japon[eé]s)\b/gi, " ")
    .replace(/\b(sub(titulado)?|dub(lado)?|sin censura|uncensored|hd|fhd|1080p|720p)\b/gi, " ")
    .replace(/(?:\bs|temporada|season)\s*\d+\b|\b\d+(?:st|nd|rd|th)\s+season/gi, " ")
    .replace(/(cap[ií]tulo|episodio|episode|ep)\s*\d+/gi, " ")
    .replace(/\s+/g, " ")
    .trim();
  if (season > 1) s += ` Season ${season}`;
  return s || t;
}

/** Clave para recordar el enlace con AniList (cada temporada por separado). */
export const normalizeTitle = (t: string) =>
  searchTitle(t).toLowerCase().replace(/[^a-z0-9áéíóúñ]+/g, " ").trim();

async function linkFor(title: string, type: MediaKind) {
  const key = (type === "MANGA" ? "manga:" : "") + normalizeTitle(title);
  let link = anilistLinks.get()[key];
  if (!link) {
    let found = await searchAnime(searchTitle(title), type);
    if (!found.length && searchTitle(title) !== title) found = await searchAnime(title, type);
    if (!found.length) return null;
    const m = found[0];
    link = { id: m.id, title: m.title.english || m.title.romaji, episodes: m.episodes ?? m.chapters };
    anilistLinks.set({ [key]: link });
  }
  return link;
}

const malIds = createStore<Record<string, number>>("jw.anilist.mal", {});

/** Id de MyAnimeList de un anime (lo pide AniSkip). Funciona sin sesión de AniList. */
export async function malIdFor(title: string): Promise<number | null> {
  const key = normalizeTitle(title);
  const hit = malIds.get()[key];
  if (hit) return hit;
  const link = await linkFor(title, "ANIME");
  if (!link) return null;
  const d = await gql<{ Media: { idMal: number | null } }>("query($m:Int){ Media(id:$m){ idMal } }", { m: link.id });
  const id = d.Media?.idMal;
  if (id) malIds.set({ [key]: id });
  return id ?? null;
}

const scrobbled = new Set<string>();

/** Marca un episodio (anime) o capítulo (manga). Solo sube el progreso, nunca lo baja. */
export async function scrobble(series: string, episode: number, type: MediaKind = "ANIME"): Promise<string | null> {
  const s = settings.get();
  if (!s.anilistToken || !s.anilistAuto || !episode) return null;
  const once = `${type}:${normalizeTitle(series)}:${episode}`;
  if (scrobbled.has(once)) return null;
  scrobbled.add(once);
  try {
    const link = await linkFor(series, type);
    if (!link) throw new Error(`no encontré «${searchTitle(series)}»`);
    const cur = await gql<{ Media: { mediaListEntry?: { progress: number; status: string } } }>(`query($m:Int){ Media(id:$m){ mediaListEntry { progress status } } }`, { m: link.id });
    if ((cur.Media.mediaListEntry?.progress ?? 0) >= episode) return null;
    await saveProgress(link.id, episode, link.episodes, cur.Media.mediaListEntry?.status === "COMPLETED");
    return `AniList: ${link.title} · ${type === "ANIME" ? "episodio" : "capítulo"} ${episode}`;
  } catch (e) {
    scrobbled.delete(once);
    throw e;
  }
}

/** Progreso guardado en AniList para un título (0 si no está en su lista). */
export async function anilistProgress(title: string, type: MediaKind = "ANIME"): Promise<number> {
  if (!settings.get().anilistToken) return 0;
  const link = await linkFor(title, type);
  if (!link) return 0;
  const d = await gql<{ Media: { mediaListEntry?: { progress: number } } }>(`query($m:Int){ Media(id:$m){ mediaListEntry { progress } } }`, { m: link.id });
  return d.Media.mediaListEntry?.progress ?? 0;
}

export async function isFavourite(title: string, type: MediaKind) {
  const link = await linkFor(title, type);
  if (!link) return false;
  const d = await gql<{ Media: { isFavourite: boolean } }>(`query($m:Int){ Media(id:$m){ isFavourite } }`, { m: link.id });
  return d.Media.isFavourite;
}

export async function toggleFavourite(title: string, type: MediaKind) {
  const link = await linkFor(title, type);
  if (!link) throw new Error(`No encontré «${title}» en AniList`);
  await gql(`mutation($m:Int){ ToggleFavourite(${type === "ANIME" ? "animeId" : "mangaId"}:$m){ anime { pageInfo { total } } } }`, { m: link.id });
  return link.title;
}

/** Número de episodio/capítulo a partir del nombre. */
export const numberIn = (name: string) => {
  const m = name.match(/(?:ep(?:isod(?:e|io))?|cap(?:[ií]tulo)?|ch(?:apter)?|#)\s*\.?\s*(\d+)/i) || name.match(/(\d+)(?!.*\d)/);
  return m ? Number(m[1]) : 0;
};
