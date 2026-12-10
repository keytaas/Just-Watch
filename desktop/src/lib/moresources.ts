import { dataSaverOn } from "./datasaver";
import { fetch } from "@tauri-apps/plugin-http";
import type { Category, Detail, Episode, Item, Kind } from "./catalog";
import type { SourceConfig } from "./store";

type Jelly = Extract<SourceConfig, { kind: "jellyfin" }>;
type Strem = Extract<SourceConfig, { kind: "stremio" }>;
type Dav = Extract<SourceConfig, { kind: "webdav" }>;

const trimEnd = (s: string) => s.replace(/\/+$/, "");
const withScheme = (s: string, def = "https://") => (/^https?:\/\//i.test(s.trim()) ? s.trim() : def + s.trim());

// ---------- Jellyfin ----------

const DEVICE = (() => {
  let d = localStorage.getItem("jw.deviceId");
  if (!d) { d = crypto.randomUUID(); localStorage.setItem("jw.deviceId", d); }
  return d;
})();
const jfSessions = new Map<string, Promise<{ token: string; user: string }>>();
const jfBase = (s: Jelly) => trimEnd(withScheme(s.server, "http://"));
const jfAuth = (token?: string) =>
  `MediaBrowser Client="Just-Play", Device="Escritorio", DeviceId="${DEVICE}", Version="1.0"${token ? `, Token="${token}"` : ""}`;

async function jfCall(s: Jelly, path: string, q: Record<string, string> = {}, token?: string, body?: unknown) {
  const url = `${jfBase(s)}/${path}${Object.keys(q).length ? "?" + new URLSearchParams(q) : ""}`;
  const r = await fetch(url, {
    method: body ? "POST" : "GET",
    // Jellyfin nuevo (10.11+) solo lee Authorization (con la sesión dentro); X-Emby-* y `api_key` ya no.
    headers: { Authorization: jfAuth(token), ...(body ? { "Content-Type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
    connectTimeout: 15000,
  });
  if (r.status === 401) throw new Error("Jellyfin: usuario, contraseña o clave incorrectos");
  if (!r.ok) throw new Error(`Jellyfin respondió ${r.status}`);
  const t = await r.text();
  return t ? JSON.parse(t) : {};
}

export function jfLogin(s: Jelly) {
  if (!jfSessions.has(s.id)) {
    const p = (async () => {
      if (!s.user) {
        const users = (await jfCall(s, "Users", {}, s.pass)) as { Id: string; Policy?: { IsAdministrator?: boolean } }[];
        const u = users.find((x) => x.Policy?.IsAdministrator) ?? users[0];
        if (!u) throw new Error("Jellyfin: la clave de API no ve usuarios");
        return { token: s.pass, user: u.Id };
      }
      const d = await jfCall(s, "Users/AuthenticateByName", {}, undefined, { Username: s.user, Pw: s.pass });
      return { token: d.AccessToken as string, user: d.User.Id as string };
    })();
    p.catch(() => jfSessions.delete(s.id));
    jfSessions.set(s.id, p);
  }
  return jfSessions.get(s.id)!;
}

function jfStream(s: Jelly, token: string, id: string, type: string) {
  const b = jfBase(s);
  if (type === "Audio") return `${b}/Audio/${id}/universal?ApiKey=${token}&DeviceId=${DEVICE}&Container=mp3,aac,m4a,flac&TranscodingContainer=ts&TranscodingProtocol=hls&AudioCodec=aac`;
  return `${b}/Videos/${id}/master.m3u8?ApiKey=${token}&MediaSourceId=${id}&DeviceId=${DEVICE}&PlaySessionId=${crypto.randomUUID()}&VideoCodec=h264,hevc&AudioCodec=aac,mp3,ac3,eac3&TranscodingMaxAudioChannels=2&SegmentContainer=ts&MaxStreamingBitrate=${dataSaverOn() ? "1500000&MaxHeight=480" : "40000000"}`;
}

function jfItem(s: Jelly, token: string, d: Record<string, any>, categoryId?: string): Item {
  const kind: Kind = d.Type === "Series" ? "series" : d.Type === "TvChannel" ? "live" : "movie";
  const tag = d.ImageTags?.Primary;
  const name = d.Type === "Audio" && d.Artists?.[0] ? `${d.Artists[0]} — ${d.Name}` : d.Name;
  return {
    sourceId: s.id, kind, id: d.Id, name, categoryId,
    poster: tag ? `${jfBase(s)}/Items/${d.Id}/Images/Primary?maxHeight=450&tag=${tag}` : undefined,
    rating: d.CommunityRating ? String(d.CommunityRating.toFixed?.(1) ?? d.CommunityRating) : undefined,
    added: d.DateCreated ? Date.parse(d.DateCreated) / 1000 : undefined,
    url: kind === "series" ? undefined : jfStream(s, token, d.Id, d.Type),
    ext: "m3u8",
  };
}

const FIELDS = "Overview,ProductionYear,CommunityRating,DateCreated,Genres";

export async function jfCategories(s: Jelly, kind: Kind): Promise<Category[]> {
  const { token, user } = await jfLogin(s);
  const views = (await jfCall(s, `Users/${user}/Views`, {}, token)).Items as Record<string, any>[];
  const out: Category[] = [];
  for (const v of views ?? []) {
    const ct = v.CollectionType ?? "mixed";
    // Solo bibliotecas de vídeo: fuera música, fotos (y «vídeos caseros y fotos»), libros, TV y colecciones.
    if (["music", "musicvideos", "playlists", "livetv", "books", "photos", "homevideos", "boxsets", "folders"].includes(ct)) continue;
    if (/fotos|photos|im[aá]genes|m[uú]sica|music/i.test(v.Name ?? "")) continue;
    const k: Kind = ct === "tvshows" ? "series" : "movie";
    if (k === kind) out.push({ sourceId: s.id, kind, id: `lib|${ct}|${v.Id}`, name: v.Name });
  }
  // Solo listas de vídeo (las de canciones van en Música).
  if (kind === "movie") {
    const lists = (await jfPlaylists(s)).filter((p) => p.mediaType !== "Audio");
    // Jellyfin no siempre rellena MediaType: se mira el primer elemento de cada lista.
    const firstType = await Promise.all(lists.map((p) =>
      jfCall(s, `Playlists/${p.id}/Items`, { UserId: user, Limit: "1" }, token).then((d) => (d.Items?.[0]?.Type as string) ?? "", () => "")));
    lists.forEach((p, i) => { if (!["Audio", "MusicVideo", "MusicAlbum", "Photo"].includes(firstType[i])) out.push({ sourceId: s.id, kind, id: `pl||${p.id}`, name: `Lista: ${p.name}` }); });
  }
  return out;
}

export async function jfPlaylists(s: Jelly) {
  const { token, user } = await jfLogin(s);
  const d = await jfCall(s, `Users/${user}/Items`, { IncludeItemTypes: "Playlist", Recursive: "true", SortBy: "SortName", Fields: "MediaType" }, token);
  return ((d.Items ?? []) as Record<string, any>[]).map((x) => ({ id: x.Id as string, name: x.Name as string, mediaType: (x.MediaType as string | undefined) ?? "" }));
}

export async function jfItems(s: Jelly, categoryId: string): Promise<Item[]> {
  const { token, user } = await jfLogin(s);
  const [type, ct, id] = categoryId.split("|");
  const d = type === "pl"
    ? await jfCall(s, `Playlists/${id}/Items`, { UserId: user, Fields: FIELDS }, token)
    : await jfCall(s, `Users/${user}/Items`, {
        ParentId: id, Recursive: "true", Fields: FIELDS, Limit: "500", SortBy: "DateCreated,SortName", SortOrder: "Descending",
        IncludeItemTypes: ct === "movies" ? "Movie" : ct === "tvshows" ? "Series" : "Movie,Video,MusicVideo,Episode",
      }, token);
  return ((d.Items ?? []) as Record<string, any>[]).map((x) => jfItem(s, token, x, categoryId));
}

export async function jfDetail(s: Jelly, item: Item): Promise<Detail> {
  const { token, user } = await jfLogin(s);
  const d = await jfCall(s, `Users/${user}/Items/${item.id}`, {}, token);
  const out: Detail = {
    plot: d.Overview, genre: (d.Genres ?? []).join(", "), year: d.ProductionYear ? String(d.ProductionYear) : undefined,
    backdrop: d.BackdropImageTags?.[0] ? `${jfBase(s)}/Items/${item.id}/Images/Backdrop?tag=${d.BackdropImageTags[0]}` : undefined,
  };
  if (item.kind === "series") {
    const eps = (await jfCall(s, `Shows/${item.id}/Episodes`, { UserId: user, Fields: "Overview" }, token)).Items as Record<string, any>[];
    const seasons: Record<number, Episode[]> = {};
    for (const e of eps ?? []) {
      const sn = e.ParentIndexNumber ?? 1;
      (seasons[sn] ??= []).push({
        id: e.Id, title: e.Name, season: sn, number: e.IndexNumber ?? (seasons[sn]?.length ?? 0) + 1,
        url: jfStream(s, token, e.Id, "Episode"), plot: e.Overview,
        poster: e.ImageTags?.Primary ? `${jfBase(s)}/Items/${e.Id}/Images/Primary?maxHeight=300&tag=${e.ImageTags.Primary}` : undefined,
      });
    }
    out.seasons = seasons;
  }
  return out;
}

export async function jfTest(s: Jelly) {
  jfSessions.delete(s.id);
  await jfLogin(s);
}

/** Olvida la sesión (p. ej. tras un 401) para volver a entrar la próxima vez. */
export const jfForget = (s: Jelly) => jfSessions.delete(s.id);

/** Enlace de reproducción de un elemento con la sesión de este equipo. */
export async function jfPlayUrl(s: Jelly, id: string, type = "Video") {
  const { token } = await jfLogin(s);
  return jfStream(s, token, id, type);
}

/** Cambia el servidor de una imagen de Jellyfin por el de esta fuente (cada equipo puede usar otra dirección). */
export function jfRebase(s: Jelly, url?: string) {
  const i = url?.indexOf("/Items/") ?? -1;
  return url && i >= 0 ? jfBase(s) + url.slice(i) : url;
}

// Sincronización con el iPhone: un documento en las preferencias de pantalla propias de la app,
// que solo ve este usuario de Jellyfin («client» admite como mucho 32 letras).
const SYNC_ID = "justwatch-sync";

/** Lee el documento de sincronización y la hora del servidor (para no depender del reloj del PC). */
/**
 * Sesión de AniList que guarda el plugin Ani-Sync de Jellyfin para este usuario.
 * Devuelve el token, o el motivo por el que no lo hay ("none" | "noplugin" | "noadmin").
 */
export async function jfAniSyncToken(s: Jelly): Promise<{ token?: string; why?: "none" | "noplugin" | "noadmin" }> {
  const { token, user } = await jfLogin(s);
  const r = await fetch(`${jfBase(s)}/Plugins/c78f11cf-93e6-4423-8c42-d2c255b70e47/Configuration`, {
    method: "GET",
    headers: { Authorization: jfAuth(token) },
    connectTimeout: 15000,
  });
  if (r.status === 404) return { why: "noplugin" };
  if (r.status === 403) return { why: "noadmin" };
  if (!r.ok) throw new Error(`Jellyfin respondió ${r.status}`);
  const norm = (x: unknown) => String(x ?? "").replace(/-/g, "").toLowerCase();
  const d = (await r.json()) as { UserConfig?: { UserId?: string; UserApiAuth?: { Name?: string | number; AccessToken?: string }[] }[] };
  const me = d.UserConfig?.find((u) => norm(u.UserId) === norm(user));
  const al = me?.UserApiAuth?.find((a) => (typeof a.Name === "string" ? a.Name.toLowerCase() === "anilist" : a.Name === 1));
  return al?.AccessToken ? { token: al.AccessToken } : { why: "none" };
}

export async function jfSyncLoad(s: Jelly): Promise<{ data?: string; date?: number }> {
  const { token, user } = await jfLogin(s);
  const r = await fetch(`${jfBase(s)}/DisplayPreferences/${SYNC_ID}?${new URLSearchParams({ userId: user, client: SYNC_ID })}`, {
    method: "GET",
    headers: { Authorization: jfAuth(token) },
    connectTimeout: 15000,
  });
  if (r.status === 401) throw new Error("Jellyfin: usuario, contraseña o clave incorrectos");
  if (!r.ok) throw new Error(`Jellyfin respondió ${r.status}`);
  const d = (await r.json()) as { CustomPrefs?: Record<string, string | null> };
  const date = Date.parse(r.headers.get("date") ?? "");
  return { data: d.CustomPrefs?.data ?? undefined, date: Number.isNaN(date) ? undefined : date };
}

export async function jfSyncSave(s: Jelly, data: string) {
  const { token, user } = await jfLogin(s);
  await jfCall(s, `DisplayPreferences/${SYNC_ID}`, { userId: user, client: SYNC_ID }, token, {
    CustomPrefs: { data },
    SortBy: "SortName",
    SortOrder: "Ascending",
    ScrollDirection: "Horizontal",
    ShowBackdrop: false,
    ShowSidebar: false,
    RememberIndexing: false,
    RememberSorting: false,
    PrimaryImageHeight: 0,
    PrimaryImageWidth: 0,
    Client: SYNC_ID,
  });
}

// ---------- Stremio ----------

const manifests = new Map<string, Promise<Record<string, any>>>();
export const stBase = (s: Strem) => trimEnd(withScheme(s.url.replace(/^stremio:\/\//i, "https://")).replace(/\/manifest\.json$/i, ""));
const stKind = (t: string): Kind | null => (t === "movie" ? "movie" : t === "series" || t === "anime" ? "series" : t === "tv" || t === "channel" ? "live" : null);

async function getJson(url: string) {
  const r = await fetch(url, { method: "GET", connectTimeout: 15000 });
  if (!r.ok) throw new Error(`El add-on respondió ${r.status}`);
  return r.json();
}

export function stManifest(s: Strem) {
  if (!manifests.has(s.id)) {
    const p = getJson(`${stBase(s)}/manifest.json`);
    p.catch(() => manifests.delete(s.id));
    manifests.set(s.id, p);
  }
  return manifests.get(s.id)!;
}

function offers(m: Record<string, any>, res: string, type: string, id: string) {
  for (const r of m.resources ?? []) {
    const name = typeof r === "string" ? r : r.name;
    if (name !== res) continue;
    const types: string[] = (typeof r === "object" && r.types) || m.types || [];
    const prefixes: string[] | undefined = (typeof r === "object" && r.idPrefixes) || m.idPrefixes;
    return types.includes(type) && (!prefixes || prefixes.some((p) => id.startsWith(p)));
  }
  return false;
}

function stItem(s: Strem, meta: Record<string, any>, type: string, categoryId?: string): Item | null {
  const t = meta.type ?? type;
  const kind = stKind(t);
  if (!kind || !meta.id || !meta.name) return null;
  return {
    sourceId: s.id, kind, id: `${t}|${meta.id}`, name: meta.name, poster: meta.poster, categoryId,
    rating: meta.imdbRating, url: kind === "series" ? undefined : `stremio://${t}/${meta.id}`,
  };
}

export async function stCategories(s: Strem, kind: Kind): Promise<Category[]> {
  const m = await stManifest(s);
  return ((m.catalogs ?? []) as Record<string, any>[])
    .filter((c) => stKind(c.type) === kind && !(c.extra ?? []).some((e: any) => e.isRequired) && !(c.extraRequired ?? []).length)
    .map((c) => ({ sourceId: s.id, kind, id: `${c.type}|${c.id}`, name: `${c.name ?? c.id} · ${m.name ?? s.name}` }));
}

export async function stItems(s: Strem, categoryId: string): Promise<Item[]> {
  const [type, id] = categoryId.split("|");
  const out: Item[] = [];
  for (const skip of [0, 100]) {
    try {
      const d = await getJson(`${stBase(s)}/catalog/${type}/${encodeURIComponent(id)}${skip ? `/skip=${skip}` : ""}.json`);
      const metas = (d.metas ?? []) as Record<string, any>[];
      out.push(...(metas.map((x) => stItem(s, x, type, categoryId)).filter(Boolean) as Item[]));
      if (metas.length < 50) break;
    } catch { break; }
  }
  const seen = new Set<string>();
  return out.filter((x) => !seen.has(x.id) && !!seen.add(x.id));
}

export async function stDetail(s: Strem, item: Item): Promise<Detail> {
  const [type, id] = item.id.split("|");
  const m = await stManifest(s);
  let meta: Record<string, any> | undefined;
  try { if (offers(m, "meta", type, id)) meta = (await getJson(`${stBase(s)}/meta/${type}/${encodeURIComponent(id)}.json`)).meta; } catch { /* sin meta */ }
  if (!meta && id.startsWith("tt")) {
    try { meta = (await getJson(`https://v3-cinemeta.strem.io/meta/${type}/${id}.json`)).meta; } catch { /* nada */ }
  }
  if (!meta) return {};
  const d: Detail = { plot: meta.description, genre: (meta.genres ?? []).join(", "), year: meta.releaseInfo, cast: (meta.cast ?? []).slice(0, 6).join(", "), backdrop: meta.background };
  if (item.kind === "series") {
    const seasons: Record<number, Episode[]> = {};
    for (const v of (meta.videos ?? []) as Record<string, any>[]) {
      const sn = v.season ?? 1;
      (seasons[sn] ??= []).push({ id: v.id, title: v.title ?? v.name ?? `Episodio ${v.episode}`, season: sn, number: v.episode ?? v.number ?? 0, url: `stremio://${type}/${v.id}`, plot: v.overview, poster: v.thumbnail });
    }
    for (const k of Object.keys(seasons)) seasons[Number(k)].sort((a, b) => a.number - b.number);
    d.seasons = seasons;
  }
  return d;
}

export interface StreamChoice { title: string; url: string; headers?: Record<string, string> }

/** Pide streams a todos los add-ons de Stremio añadidos para `stremio://tipo/id`. */
export async function stremioStreams(all: SourceConfig[], ref: string): Promise<StreamChoice[]> {
  const m = ref.match(/^stremio:\/\/([^/]+)\/(.+)$/);
  if (!m) return [];
  const [, type, id] = m;
  const lists = await Promise.all(all.filter((x): x is Strem => x.kind === "stremio").map(async (s) => {
    try {
      const man = await stManifest(s);
      if (!offers(man, "stream", type, id)) return [];
      const d = await getJson(`${stBase(s)}/stream/${type}/${encodeURIComponent(id)}.json`);
      return ((d.streams ?? []) as Record<string, any>[]).filter((x) => x.url).map((x) => ({
        title: `${man.name ?? s.name}: ${[x.name, x.title ?? x.description].filter(Boolean).join(" — ").replace(/\n/g, " · ")}`,
        url: x.url as string,
        headers: x.behaviorHints?.proxyHeaders?.request,
      }));
    } catch { return []; }
  }));
  return lists.flat();
}

export async function stTest(s: Strem) {
  manifests.delete(s.id);
  const m = await stManifest(s);
  if (!m.id) throw new Error("Eso no parece un manifest de Stremio");
  return m.name as string;
}

// ---------- WebDAV (también Put.io y TorBox) ----------

export const DAV_PRESETS = { putio: "https://webdav.put.io", torbox: "https://webdav.torbox.app" } as const;
const VIDEO = /\.(mp4|m4v|mov|mkv|avi|webm|ts|m2ts|wmv|flv|mpg|mpeg)$/i;
const davRoot = (s: Dav) => trimEnd(withScheme(s.server || DAV_PRESETS[s.flavor as keyof typeof DAV_PRESETS] || "")) + "/";
export const davHeaders = (s: Dav): Record<string, string> =>
  s.user || s.pass ? { Authorization: "Basic " + btoa(unescape(encodeURIComponent(`${s.user}:${s.pass}`))) } : {};

interface DavEntry { url: string; name: string; folder: boolean }

async function propfind(s: Dav, url: string): Promise<DavEntry[]> {
  const r = await fetch(url, {
    method: "PROPFIND",
    headers: { Depth: "1", "Content-Type": "application/xml", ...davHeaders(s) },
    body: `<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/></d:prop></d:propfind>`,
    connectTimeout: 20000,
  });
  if (r.status === 401 || r.status === 403) throw new Error("WebDAV: usuario o contraseña incorrectos");
  if (!r.ok && r.status !== 207) throw new Error(`WebDAV respondió ${r.status}`);
  const doc = new DOMParser().parseFromString(await r.text(), "application/xml");
  const self = new URL(url).pathname.replace(/\/+$/, "");
  return [...doc.getElementsByTagNameNS("DAV:", "response")].map((resp) => {
    const href = resp.getElementsByTagNameNS("DAV:", "href")[0]?.textContent ?? "";
    const full = new URL(href, url).toString();
    const path = new URL(full).pathname.replace(/\/+$/, "");
    const display = resp.getElementsByTagNameNS("DAV:", "displayname")[0]?.textContent;
    const name = display || decodeURIComponent(path.split("/").pop() ?? "");
    return { url: full, name, folder: resp.getElementsByTagNameNS("DAV:", "collection").length > 0, path };
  }).filter((e) => e.path !== self);
}

const cleanTitle = (f: string) => f.replace(/\.[^.]+$/, "").replace(/[._]+/g, " ").replace(/\s*[[(][^\])]*[\])]\s*/g, " ").trim() || f;

function davItem(s: Dav, e: DavEntry, categoryId: string): Item {
  return { sourceId: s.id, kind: "movie", id: e.url, name: cleanTitle(e.name), categoryId, url: e.url, ext: e.name.split(".").pop()?.toLowerCase() };
}

export async function davCategories(s: Dav, kind: Kind): Promise<Category[]> {
  if (kind !== "movie") return [];
  const root = davRoot(s);
  const entries = await propfind(s, root);
  const cats = entries.filter((e) => e.folder).map((e) => ({ sourceId: s.id, kind, id: e.url, name: e.name }));
  if (entries.some((e) => !e.folder && VIDEO.test(e.name))) cats.unshift({ sourceId: s.id, kind, id: root, name: `${s.name} (raíz)` });
  return cats;
}

export async function davItems(s: Dav, categoryId: string): Promise<Item[]> {
  const out: Item[] = [];
  const walk = async (url: string, depth: number) => {
    const entries = await propfind(s, url);
    out.push(...entries.filter((e) => !e.folder && VIDEO.test(e.name)).map((e) => davItem(s, e, categoryId)));
    if (depth >= 4 || url === davRoot(s)) return;
    for (const f of entries.filter((e) => e.folder)) {
      if (out.length >= 2000) break;
      try { await walk(f.url, depth + 1); } catch { /* carpeta inaccesible */ }
    }
  };
  await walk(categoryId, 0);
  return out.sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
}

export async function davTest(s: Dav) {
  await propfind(s, davRoot(s));
}

// ---------- Música de Jellyfin (pestaña «Mi servidor» de Música) ----------

export interface JfTile { id: string; name: string; sub: string; thumb?: string; kind: "album" | "playlist" | "artist" }

const jfImg = (s: Jelly, d: Record<string, any>, size = 300) => {
  const tag = d.ImageTags?.Primary;
  if (tag) return `${jfBase(s)}/Items/${d.Id}/Images/Primary?maxHeight=${size}&tag=${tag}`;
  if (d.AlbumId && d.AlbumPrimaryImageTag) return `${jfBase(s)}/Items/${d.AlbumId}/Images/Primary?maxHeight=${size}&tag=${d.AlbumPrimaryImageTag}`;
  return undefined;
};

/** Audio en mp3/aac directo (sin HLS) para el reproductor de la app. */
const jfAudio = (s: Jelly, token: string, id: string) =>
  `${jfBase(s)}/Audio/${id}/universal?ApiKey=${token}&DeviceId=${DEVICE}&Container=mp3,aac,m4a,flac,ogg,opus,webm&TranscodingContainer=mp3&TranscodingProtocol=http&AudioCodec=mp3&MaxStreamingBitrate=${dataSaverOn() ? 128000 : 320000}`;

function jfSong(s: Jelly, token: string, d: Record<string, any>) {
  const secs = d.RunTimeTicks ? Math.round(d.RunTimeTicks / 1e7) : 0;
  return {
    videoId: `jf:${d.Id}`,
    title: d.Name as string,
    artist: ((d.Artists as string[] | undefined)?.join(", ") || d.AlbumArtist || "") as string,
    album: d.Album as string | undefined,
    thumb: jfImg(s, d),
    duration: secs ? `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}` : undefined,
    src: jfAudio(s, token, d.Id),
  };
}

/** Listas de canciones y álbumes recientes de su servidor. */
export async function jfMusicHome(s: Jelly): Promise<{ lists: JfTile[]; albums: JfTile[] }> {
  const { token, user } = await jfLogin(s);
  const [pls, albums] = await Promise.all([
    jfCall(s, `Users/${user}/Items`, { IncludeItemTypes: "Playlist", Recursive: "true", SortBy: "SortName", Fields: "MediaType,ChildCount" }, token),
    jfCall(s, `Users/${user}/Items`, { IncludeItemTypes: "MusicAlbum", Recursive: "true", SortBy: "DateCreated", SortOrder: "Descending", Limit: "60" }, token),
  ]);
  const lists = ((pls.Items ?? []) as Record<string, any>[]).filter((x) => !x.MediaType || x.MediaType === "Audio");
  // Sin MediaType: se mira el primer elemento para no mezclar listas de vídeo.
  const first = await Promise.all(lists.map((p) => p.MediaType ? Promise.resolve("Audio")
    : jfCall(s, `Playlists/${p.Id}/Items`, { UserId: user, Limit: "1" }, token).then((d) => (d.Items?.[0]?.Type as string) ?? "", () => "")));
  return {
    lists: lists.filter((_, i) => first[i] === "Audio").map((x) => ({ id: x.Id, name: x.Name, sub: x.ChildCount ? `${x.ChildCount} canciones` : "Lista", thumb: jfImg(s, x), kind: "playlist" as const })),
    albums: ((albums.Items ?? []) as Record<string, any>[]).map((x) => ({ id: x.Id, name: x.Name, sub: x.AlbumArtist ?? (x.Artists?.[0] ?? ""), thumb: jfImg(s, x), kind: "album" as const })),
  };
}

/** Canciones de un álbum o una lista. */
export async function jfMusicSongs(s: Jelly, tile: JfTile) {
  const { token, user } = await jfLogin(s);
  const d = tile.kind === "playlist"
    ? await jfCall(s, `Playlists/${tile.id}/Items`, { UserId: user }, token)
    : await jfCall(s, `Users/${user}/Items`, { ParentId: tile.id, IncludeItemTypes: "Audio", Recursive: "true", SortBy: "ParentIndexNumber,IndexNumber,SortName" }, token);
  return ((d.Items ?? []) as Record<string, any>[]).filter((x) => x.Type === "Audio").map((x) => jfSong(s, token, x));
}

/** Busca canciones en su servidor. */
export async function jfMusicSearch(s: Jelly, q: string) {
  const { token, user } = await jfLogin(s);
  const d = await jfCall(s, `Users/${user}/Items`, { SearchTerm: q, IncludeItemTypes: "Audio", Recursive: "true", Limit: "100" }, token);
  return ((d.Items ?? []) as Record<string, any>[]).map((x) => jfSong(s, token, x));
}
