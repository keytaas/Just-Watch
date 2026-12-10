import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { fetch } from "@tauri-apps/plugin-http";
import { createStore, settings } from "./store";

listen<string>("anilist://token", (e) => { localStorage.removeItem(REJECTED); settings.set({ anilistToken: e.payload }); });

/** Token que AniList rechazó en este equipo: no se vuelve a coger de la sincronización ni de Jellyfin. */
const REJECTED = "jw.anilist.rejected";
export const isRejected = (t: string) => !!t && localStorage.getItem(REJECTED) === t;
/** Cambios de sesión que no deben llevarse al otro equipo (los mira sync.ts). */
export const tokenFlags = { silent: false };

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
    if (r.status === 401 || r.status === 400 && /token/i.test(j.errors[0].message)) {
      // Se cierra solo aquí: en el otro equipo la sesión puede seguir valiendo.
      if (token) localStorage.setItem(REJECTED, token);
      tokenFlags.silent = true;
      try { settings.set({ anilistToken: "" }); } finally { tokenFlags.silent = false; }
    }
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
export const anilistLinks = createStore<Record<string, { id: number; title: string; episodes?: number; romaji?: string; english?: string }>>("jw.anilist.links3", {});

/** Temporada escrita en el título («S3», «Temporada 2», «2nd Season»…), o 0. */
const seasonIn = (t: string) => {
  const m = t.match(/(?:\bs|temporada|season)\s*(\d+)\b/i) || t.match(/\b(\d+)(?:st|nd|rd|th)\s+season/i);
  return m ? Number(m[1]) : 0;
};

/** Formato que indica el título (película, especial, OVA…), para elegir bien entre los resultados. */
export function formatIn(t: string): string | null {
  if (/pel[ií]cula|\bmovie\b|\bfilm\b|gekijouban|劇場版/i.test(t)) return "MOVIE";
  if (/\bspecials?\b|\bespecial(es)?\b/i.test(t)) return "SPECIAL";
  if (/\bova\b/i.test(t)) return "OVA";
  if (/\bona\b/i.test(t)) return "ONA";
  return null;
}

/** Título limpio para buscar en AniList: sin idioma del doblaje, etiquetas ni formato, y la temporada como «Season N». */
export function searchTitle(t: string) {
  const season = seasonIn(t);
  let s = t
    .replace(/\[[^\]]*\]|\([^)]*\)|~[^~]*~/g, " ")
    .replace(/\b(audio\s+)?(latino|castellano|español|espanol|japon[eé]s)\b/gi, " ")
    .replace(/\b(sub(titulado)?|dub(lado)?|sin censura|uncensored|hd|fhd|1080p|720p)\b/gi, " ")
    .replace(/\b(la\s+)?pel[ií]cula\b|\bthe\s+movie\b|\bmovie\b|\bspecials?\b|\bespecial(es)?\b|\bova\b|\bona\b/gi, " ")
    .replace(/(?:\bs|temporada|season)\s*\d+\b|\b\d+(?:st|nd|rd|th)\s+season/gi, " ")
    .replace(/(cap[ií]tulo|episodio|episode|ep)\s*\d+/gi, " ")
    .replace(/[;:,.\-–—\s]+$/g, "")
    .replace(/\s+/g, " ")
    .trim();
  if (season > 1) s += ` Season ${season}`;
  return s || t;
}

/** Clave para recordar el enlace con AniList (cada temporada y cada formato por separado). */
export const normalizeTitle = (t: string) =>
  (formatIn(t) ? formatIn(t)!.toLowerCase() + ":" : "") + searchTitle(t).toLowerCase().replace(/[^a-z0-9áéíóúñ]+/g, " ").trim();

/** Variantes del título, de la más fiel a la más corta: limpio, sin el subtítulo («Takagi-san: Experta…» → «Takagi-san»), original. */
function candidates(title: string) {
  const clean = searchTitle(title);
  const head = clean.split(/\s*[:;|]\s*|\s+-\s+/)[0].trim();
  return [...new Set([clean, head.length >= 3 ? head : "", title].filter(Boolean))];
}

async function linkFor(title: string, type: MediaKind) {
  const key = (type === "MANGA" ? "manga:" : "") + normalizeTitle(title);
  let link = anilistLinks.get()[key];
  if (!link) {
    const fmt = type === "ANIME" ? formatIn(title) : null;
    let m: (AniMedia & { chapters?: number }) | undefined;
    for (const q of candidates(title)) {
      const found = await searchAnime(q, type);
      if (!found.length) continue;
      // Si el título dice «película» o «especial», se prefiere ese formato; si no, una serie de TV antes que un especial.
      m = (fmt && found.find((x) => x.format === fmt)) || (!fmt && found.find((x) => x.format === "TV")) || found[0];
      break;
    }
    if (!m) return null;
    link = { id: m.id, title: m.title.english || m.title.romaji, episodes: m.episodes ?? m.chapters, romaji: m.title.romaji, english: m.title.english };
    anilistLinks.set({ [key]: link });
  }
  return link;
}

/** Nombres estándar de una obra según AniList (romaji e inglés), o null si no se encuentra. */
export async function standardNames(title: string, type: MediaKind = "ANIME") {
  try {
    const l = await linkFor(title, type);
    if (!l) return null;
    if (!l.romaji) {
      const d = await gql<{ Media: { title: { romaji: string; english?: string } } }>("query($m:Int){ Media(id:$m){ title { romaji english } } }", { m: l.id });
      l.romaji = d.Media.title.romaji; l.english = d.Media.title.english;
      anilistLinks.set({ [(type === "MANGA" ? "manga:" : "") + normalizeTitle(title)]: l });
    }
    return { romaji: l.romaji, english: l.english || undefined };
  } catch { return null; }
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
    if (!link) throw new Error(`no encontré «${candidates(series).join("» ni «")}»`);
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

/** Estados de AniList con su nombre en español. */
export const AL_STATUS: { id: string; anime: string; manga: string }[] = [
  { id: "CURRENT", anime: "Viendo", manga: "Leyendo" },
  { id: "PLANNING", anime: "Planeado", manga: "Planeado" },
  { id: "COMPLETED", anime: "Completado", manga: "Completado" },
  { id: "REPEATING", anime: "Volviendo a ver", manga: "Releyendo" },
  { id: "PAUSED", anime: "Pausado", manga: "Pausado" },
  { id: "DROPPED", anime: "Abandonado", manga: "Abandonado" },
];

/** Lo que el usuario tiene en AniList de un título: nota del 1 al 10 (0 = sin nota) y estado ("" = no está en su lista). */
export async function myEntry(title: string, type: MediaKind) {
  const link = await linkFor(title, type);
  if (!link) return { score: 0, status: "" };
  const d = await gql<{ Media: { mediaListEntry?: { score: number; status: string } } }>(`query($m:Int){ Media(id:$m){ mediaListEntry { score(format: POINT_10) status } } }`, { m: link.id });
  return { score: Math.round(d.Media.mediaListEntry?.score ?? 0), status: d.Media.mediaListEntry?.status ?? "" };
}

/** Puntúa del 1 al 10 (0 quita la nota). Si no estaba en su lista, AniList lo añade. */
export async function setScore(title: string, type: MediaKind, score: number) {
  const link = await linkFor(title, type);
  if (!link) throw new Error(`No encontré «${title}» en AniList`);
  await gql(`mutation($m:Int,$s:Int){ SaveMediaListEntry(mediaId:$m, scoreRaw:$s){ id } }`, { m: link.id, s: Math.max(0, Math.min(10, score)) * 10 });
  return link.title;
}

/** Cambia el estado en su lista ("" lo quita de la lista). */
export async function setStatus(title: string, type: MediaKind, status: string) {
  const link = await linkFor(title, type);
  if (!link) throw new Error(`No encontré «${title}» en AniList`);
  if (!status) {
    const d = await gql<{ Media: { mediaListEntry?: { id: number } } }>(`query($m:Int){ Media(id:$m){ mediaListEntry { id } } }`, { m: link.id });
    if (d.Media.mediaListEntry) await gql(`mutation($i:Int){ DeleteMediaListEntry(id:$i){ deleted } }`, { i: d.Media.mediaListEntry.id });
  } else {
    await gql(`mutation($m:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$m, status:$s){ id } }`, { m: link.id, s: status });
  }
  return link.title;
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


/** Lo que muestra Inicio: estrenos en emisión y populares de la temporada, con banner grande. */
export interface Showcase { id: number; title: { romaji: string; english?: string }; bannerImage?: string; coverImage: { extraLarge?: string; large: string; color?: string }; description?: string; genres?: string[]; averageScore?: number; format?: string; episodes?: number; type: MediaKind }

const SHOW = "id type title { romaji english } bannerImage coverImage { extraLarge large color } description(asHtml:false) genres averageScore format episodes chapters";
const showcaseCache = new Map<string, Promise<Showcase[]>>();

export function showcase(kind: "trending" | "popular" | "manga", adult = false): Promise<Showcase[]> {
  const key = `${kind}:${adult}`;
  if (!showcaseCache.has(key)) {
    const q = kind === "manga"
      ? `query($a:Boolean){ Page(perPage:24){ media(type:MANGA, sort:TRENDING_DESC, isAdult:$a, countryOfOrigin:"JP"){ ${SHOW} } } }`
      : kind === "trending"
        ? `query($a:Boolean){ Page(perPage:24){ media(type:ANIME, sort:TRENDING_DESC, status:RELEASING, isAdult:$a){ ${SHOW} } } }`
        : `query($a:Boolean){ Page(perPage:24){ media(type:ANIME, sort:POPULARITY_DESC, status_in:[RELEASING,FINISHED], startDate_greater:${(new Date().getFullYear() - 1) * 10000}, isAdult:$a){ ${SHOW} } } }`;
    const pr = gql<{ Page: { media: Showcase[] } }>(q, { a: adult }).then((d) => d.Page.media);
    pr.catch(() => showcaseCache.delete(key));
    showcaseCache.set(key, pr);
  }
  return showcaseCache.get(key)!;
}

/** Nombre para buscar en las fuentes: inglés si lo hay, si no romaji. */
export const searchName = (m: { title: { romaji: string; english?: string } }) => m.title.english || m.title.romaji;

const altCache = new Map<string, Promise<string[]>>();
/** Otros nombres (inglés y romaji) de lo que se busca, para encontrarlo en fuentes que usan el otro. */
export function altNames(q: string): Promise<string[]> {
  const key = q.trim().toLowerCase();
  if (!altCache.has(key)) {
    const pr = gql<{ Page: { media: { title: { romaji: string; english?: string } }[] } }>(
      "query($q:String){ Page(perPage:1){ media(search:$q, sort:SEARCH_MATCH){ title { romaji english } } } }", { q },
    )
      .then((d) => {
        const t = d.Page.media[0]?.title;
        if (!t) return [];
        return [t.english, t.romaji].filter((x): x is string => !!x && x.trim().toLowerCase() !== key);
      })
      .catch(() => [] as string[]);
    altCache.set(key, pr);
  }
  return altCache.get(key)!;
}
