import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { createStore } from "./store";

export const ytm = createStore<{ loggedIn: boolean }>("jw.ytm", { loggedIn: false });

invoke<boolean>("ytm_logged_in").then((v) => ytm.set({ loggedIn: v }));
listen("ytm://logged-in", () => ytm.set({ loggedIn: true }));

export const ytmLogin = () => invoke("ytm_login");
/** Abre la canción en la ventana «YouTube Music» de la app (una sola, reutilizada). */
export const ytmPlay = (videoId: string) => invoke("ytm_play", { videoId });
export const ytmLogout = async () => {
  await invoke("ytm_logout");
  ytm.set({ loggedIn: false });
};
export const ytmSetCookies = async (cookies: string) => {
  await invoke("ytm_set_cookies", { cookies });
  ytm.set({ loggedIn: true });
};

const call = (endpoint: string, body: Record<string, unknown>) => invoke<any>("ytm_call", { endpoint, body });

export interface Song {
  videoId: string;
  title: string;
  artist: string;
  album?: string;
  thumb?: string;
  duration?: string;
  /** Sección del historial ("Hoy", "Ayer", "Esta semana"…). */
  group?: string;
  /** Audio directo (música de su Jellyfin); sin esto es un vídeo de YouTube. */
  src?: string;
}

const text = (o: any): string => (o?.runs ? o.runs.map((r: any) => r.text).join("") : o?.simpleText ?? "");

function thumb(o: any): string | undefined {
  // Llega como renderer con .thumbnail, como thumbnailRenderer (.musicThumbnailRenderer) o como lista suelta.
  const list =
    o?.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails ??
    o?.musicThumbnailRenderer?.thumbnail?.thumbnails ??
    o?.thumbnail?.thumbnails ??
    o?.croppedSquareThumbnailRenderer?.thumbnail?.thumbnails ??
    o?.thumbnails;
  let u: string | undefined = list?.[list.length - 1]?.url;
  if (u?.startsWith("//")) u = "https:" + u;
  return u?.replace(/=w\d+-h\d+/, "=w300-h300");
}

/** Convierte un musicResponsiveListItemRenderer en canción. */
function song(r: any, group?: string): Song | null {
  const cols = r.flexColumns?.map((c: any) => c.musicResponsiveListItemFlexColumnRenderer?.text) ?? [];
  const videoId =
    r.playlistItemData?.videoId ??
    r.overlay?.musicItemThumbnailOverlayRenderer?.content?.musicPlayButtonRenderer?.playNavigationEndpoint?.watchEndpoint?.videoId;
  if (!videoId) return null;
  const by = (cols[1]?.runs ?? []).map((x: any) => x.text).filter((t: string) => t.trim() && t.trim() !== "•");
  const fixed = r.fixedColumns?.[0]?.musicResponsiveListItemFixedColumnRenderer?.text;
  return {
    videoId,
    title: text(cols[0]),
    artist: by[0] ?? "",
    album: text(cols[2]) || by[1],
    thumb: thumb(r),
    duration: text(fixed) || undefined,
    group,
  };
}

function walkSongs(json: any): Song[] {
  const out: Song[] = [];
  const visit = (o: any, group?: string) => {
    if (!o || typeof o !== "object") return;
    if (Array.isArray(o)) return o.forEach((x) => visit(x, group));
    if (o.musicShelfRenderer) {
      const g = text(o.musicShelfRenderer.title) || group;
      for (const c of o.musicShelfRenderer.contents ?? []) {
        const s = c.musicResponsiveListItemRenderer && song(c.musicResponsiveListItemRenderer, g);
        if (s) out.push(s);
      }
      return;
    }
    if (o.musicResponsiveListItemRenderer) {
      const s = song(o.musicResponsiveListItemRenderer, group);
      if (s) out.push(s);
      return;
    }
    for (const v of Object.values(o)) visit(v, group);
  };
  visit(json);
  return out;
}

/** Búsqueda en YouTube normal (vídeos largos, mixes, directos): API pública de búsqueda, sin sesión. */
export async function searchYouTube(q: string): Promise<Song[]> {
  // Por el cliente HTTP de la app (Rust): desde la webview, YouTube ve un Origin extraño y responde 403.
  const { invoke } = await import("@tauri-apps/api/core");
  const r = await invoke<{ statusCode: number; body: string }>("ext_http", {
    req: {
      method: "POST",
      url: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false",
      headers: { "Content-Type": "application/json", Origin: "https://www.youtube.com", Referer: "https://www.youtube.com/", "X-Youtube-Client-Name": "1", "X-Youtube-Client-Version": "2.20251201.00.00" },
      body: JSON.stringify({ query: q, params: "EgIQAQ%3D%3D", context: { client: { clientName: "WEB", clientVersion: "2.20251201.00.00", hl: "es", gl: "ES" } } }),
    },
  });
  if (r.statusCode < 200 || r.statusCode >= 300) throw new Error(`YouTube respondió ${r.statusCode}`);
  const j = JSON.parse(r.body);
  const out: Song[] = [];
  const walk = (o: any) => {
    if (!o || typeof o !== "object") return;
    const v = o.videoRenderer;
    if (v?.videoId && !out.some((x) => x.videoId === v.videoId)) {
      const live = (v.badges ?? []).some((b: any) => /LIVE/.test(b?.metadataBadgeRenderer?.style ?? "")) || !v.lengthText;
      out.push({ videoId: v.videoId, title: text(v.title), artist: text(v.ownerText ?? v.longBylineText), thumb: `https://i.ytimg.com/vi/${v.videoId}/mqdefault.jpg`, duration: live ? "EN VIVO" : text(v.lengthText) || undefined });
      return;
    }
    for (const k in o) walk(o[k]);
  };
  walk(j.contents);
  return out;
}

export const search = async (q: string) => walkSongs(await call("search", { query: q, params: "EgWKAQIIAWoMEA4QChADEAQQCRAF" }));
export const history = async () => walkSongs(await call("browse", { browseId: "FEmusic_history" }));
export const liked = async () => walkSongs(await call("browse", { browseId: "VLLM" }));
export const librarySongs = async () => walkSongs(await call("browse", { browseId: "FEmusic_liked_videos" }));

export interface YtPlaylist { id: string; title: string; subtitle: string; thumb?: string }

/** Listas guardadas o creadas en la cuenta. */
export async function playlists(): Promise<YtPlaylist[]> {
  const j = await call("browse", { browseId: "FEmusic_liked_playlists" });
  const out: YtPlaylist[] = [];
  const visit = (o: any) => {
    if (!o || typeof o !== "object") return;
    if (Array.isArray(o)) return o.forEach(visit);
    const r = o.musicTwoRowItemRenderer;
    if (r) {
      const id = r.navigationEndpoint?.browseEndpoint?.browseId;
      if (id?.startsWith("VL") && !out.some((x) => x.id === id)) out.push({ id, title: text(r.title), subtitle: text(r.subtitle), thumb: thumb(r.thumbnailRenderer ?? r) });
      return;
    }
    Object.values(o).forEach(visit);
  };
  visit(j);
  return out;
}

export const playlistSongs = async (id: string) => walkSongs(await call("browse", { browseId: id.startsWith("VL") ? id : "VL" + id }));
/** Añade una canción a una lista de la cuenta (sin duplicar). */
export async function addToPlaylist(videoId: string, playlistId: string) {
  const id = playlistId.startsWith("VL") ? playlistId.slice(2) : playlistId;
  const j = await call("browse/edit_playlist", { playlistId: id, actions: [{ action: "ACTION_ADD_VIDEO", addedVideoId: videoId, dedupeOption: "DEDUPE_OPTION_SKIP" }] });
  if (j?.status && j.status !== "STATUS_SUCCEEDED") throw new Error("YouTube no aceptó el cambio en la lista.");
}

const fold = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim();

/** Lista a la que van las descargas (la sigue MeTube). Por defecto, la que se llame «máster». */
export const downloadList = () => ({ id: localStorage.getItem("jw.ytm.master"), title: localStorage.getItem("jw.ytm.masterTitle") });
export function setDownloadList(l: YtPlaylist) {
  localStorage.setItem("jw.ytm.master", l.id);
  localStorage.setItem("jw.ytm.masterTitle", l.title);
  localStorage.setItem("jw.ytm.masterPicked", "1");
}

async function masterId(): Promise<string> {
  const saved = localStorage.getItem("jw.ytm.master");
  if (saved) return saved;
  const lists = await playlists();
  const hit = lists.find((l) => fold(l.title) === "master") ?? lists.find((l) => fold(l.title).includes("master"));
  if (!hit) throw new Error("No encontré su lista «máster» en YouTube Music. Revise que esté guardada en su biblioteca.");
  localStorage.setItem("jw.ytm.master", hit.id);
  localStorage.setItem("jw.ytm.masterTitle", hit.title);
  return hit.id;
}

/** «Descargar» música = añadirla a la lista «máster»: MeTube la descarga y Jellyfin la ordena. */
export async function sendToMaster(videoId: string) {
  try {
    await addToPlaylist(videoId, await masterId());
  } catch (e) {
    if (localStorage.getItem("jw.ytm.masterPicked")) throw e;
    localStorage.removeItem("jw.ytm.master");
    await addToPlaylist(videoId, await masterId());
  }
}

export const rate = (videoId: string, like: boolean) => call(like ? "like/like" : "like/removelike", { target: { videoId } });

export async function account(): Promise<{ name: string; photo?: string; handle?: string }> {
  const j = await call("account/account_menu", {});
  let header: any;
  const find = (o: any) => {
    if (!o || typeof o !== "object" || header) return;
    if (o.activeAccountHeaderRenderer) header = o.activeAccountHeaderRenderer;
    else Object.values(o).forEach(find);
  };
  find(j);
  return { name: text(header?.accountName) || "Su cuenta", photo: thumb({ thumbnails: header?.accountPhoto?.thumbnails }), handle: text(header?.channelHandle) };
}

export interface Stats { topArtists: { name: string; count: number; thumb?: string }[]; topSongs: (Song & { count: number })[]; total: number }

/** Estadísticas sencillas a partir del historial que da YouTube Music. */
export function stats(songs: Song[]): Stats {
  const artists = new Map<string, { name: string; count: number; thumb?: string }>();
  const tracks = new Map<string, Song & { count: number }>();
  for (const s of songs) {
    const a = artists.get(s.artist) ?? { name: s.artist, count: 0, thumb: s.thumb };
    a.count++;
    artists.set(s.artist, a);
    const t = tracks.get(s.videoId) ?? { ...s, count: 0 };
    t.count++;
    tracks.set(s.videoId, t);
  }
  return {
    topArtists: [...artists.values()].filter((a) => a.name).sort((a, b) => b.count - a.count).slice(0, 10),
    topSongs: [...tracks.values()].sort((a, b) => b.count - a.count).slice(0, 10),
    total: songs.length,
  };
}

// ------------------------------------------------------------------ feed y colas

export type HomeItem =
  | { kind: "song"; song: Song }
  /** Vídeo musical: miniatura 16:9. */
  | { kind: "video"; song: Song }
  | { kind: "list"; title: string; subtitle: string; thumb?: string; playlistId: string; browseId?: string; album?: boolean }
  | { kind: "artist"; id: string; name: string; subtitle: string; thumb?: string };
export interface HomeShelf { title: string; items: HomeItem[] }
export interface HomeChip { title: string; params: string }
export interface MoodTile { title: string; params: string; color: string }

/** Cómo se dibuja una fila: canciones en columnas, vídeos anchos, artistas en círculo o portadas. */
export function shelfStyle(s: HomeShelf): "songs" | "videos" | "artists" | "covers" {
  const n = Math.max(s.items.length, 1);
  const count = (k: HomeItem["kind"]) => s.items.filter((i) => i.kind === k).length;
  if (count("artist") * 2 > n) return "artists";
  if (count("video") * 2 > n) return "videos";
  if (count("song") * 2 > n) return "songs";
  return "covers";
}

function twoRow(r: any): HomeItem | null {
  const title = text(r.title);
  if (!title) return null;
  const subtitle = text(r.subtitle);
  const th = thumb(r.thumbnailRenderer ?? r);
  const wide = String(r.aspectRatio ?? "").includes("16_9");
  const vid = r.navigationEndpoint?.watchEndpoint?.videoId;
  if (vid) {
    const by = (r.subtitle?.runs ?? []).map((x: any) => x.text).filter((t: string) => t.trim() && t.trim() !== "•");
    const s: Song = { videoId: vid, title, artist: by[0] === "Canción" || by[0] === "Song" || by[0] === "Vídeo" || by[0] === "Video" ? by[1] ?? "" : by[0] ?? "", thumb: th };
    return { kind: wide ? "video" : "song", song: s };
  }
  const be = r.navigationEndpoint?.browseEndpoint;
  const pageType = be?.browseEndpointContextSupportedConfigs?.browseEndpointContextMusicConfig?.pageType;
  if (pageType === "MUSIC_PAGE_TYPE_ARTIST" && be?.browseId) return { kind: "artist", id: be.browseId, name: title, subtitle, thumb: th };
  const play = r.thumbnailOverlay?.musicItemThumbnailOverlayRenderer?.content?.musicPlayButtonRenderer?.playNavigationEndpoint;
  const playlistId = play?.watchPlaylistEndpoint?.playlistId ?? play?.watchEndpoint?.playlistId;
  if (!playlistId) return null;
  return { kind: "list", title, subtitle, thumb: th, playlistId, browseId: be?.browseId, album: pageType === "MUSIC_PAGE_TYPE_ALBUM" };
}

function shelvesIn(j: any): HomeShelf[] {
  const out: HomeShelf[] = [];
  const visit = (o: any) => {
    if (!o || typeof o !== "object") return;
    if (Array.isArray(o)) return o.forEach(visit);
    const shelf = o.musicCarouselShelfRenderer;
    if (shelf) {
      const title = text(shelf.header?.musicCarouselShelfBasicHeaderRenderer?.title);
      const items: HomeItem[] = [];
      for (const c of shelf.contents ?? []) {
        if (c.musicResponsiveListItemRenderer) {
          const s = song(c.musicResponsiveListItemRenderer);
          if (s) items.push({ kind: "song", song: s });
        } else if (c.musicTwoRowItemRenderer) {
          const it = twoRow(c.musicTwoRowItemRenderer);
          if (it) items.push(it);
        }
      }
      if (title && items.length) out.push({ title, items });
      return;
    }
    Object.values(o).forEach(visit);
  };
  visit(j);
  return out;
}

function findAll(o: any, key: string, out: any[] = []): any[] {
  if (!o || typeof o !== "object") return out;
  if (Array.isArray(o)) { o.forEach((x) => findAll(x, key, out)); return out; }
  for (const [k, v] of Object.entries(o)) { if (k === key) out.push(v); else findAll(v, key, out); }
  return out;
}
const nextToken = (j: any): string | undefined => findAll(j, "nextContinuationData")[0]?.continuation;

/** «Mi feed»: las estanterías de la portada de YouTube Music (con su cuenta, personalizadas). */
export async function home(): Promise<HomeShelf[]> {
  return (await homePage()).shelves;
}

/** Inicio con sus filtros de arriba y varias páginas más (como al bajar en YouTube Music). */
export async function homePage(params?: string, pages = 4): Promise<{ shelves: HomeShelf[]; chips: HomeChip[] }> {
  const j = await call("browse", { browseId: "FEmusic_home", ...(params ? { params } : {}) });
  let shelves = shelvesIn(j);
  const chips: HomeChip[] = findAll(j, "chipCloudChipRenderer")
    .map((c) => ({ title: text(c.text), params: c.navigationEndpoint?.browseEndpoint?.params }))
    .filter((c) => c.title && c.params);
  let token = nextToken(j);
  for (let n = 0; token && n < pages; n++) {
    const t = encodeURIComponent(token);
    const more = await call(`browse?ctoken=${t}&continuation=${t}&type=next`, {}).catch(() => null);
    const next = more ? shelvesIn(more) : [];
    if (!next.length) break;
    shelves = shelves.concat(next);
    token = nextToken(more);
  }
  const seen = new Set<string>();
  return { shelves: shelves.filter((s) => !seen.has(s.title) && !!seen.add(s.title)), chips };
}

/** «Géneros y estados de ánimo». */
export async function moods(): Promise<MoodTile[]> {
  const j = await call("browse", { browseId: "FEmusic_moods_and_genres" });
  const seen = new Set<string>();
  return findAll(j, "musicNavigationButtonRenderer")
    .map((b) => {
      const argb = Number(b.solid?.leftStripeColor ?? 0xff7a5cff) >>> 0;
      return { title: text(b.buttonText), params: b.clickCommand?.browseEndpoint?.params, color: `#${(argb & 0xffffff).toString(16).padStart(6, "0")}` };
    })
    .filter((m) => m.title && m.params && !seen.has(m.params) && !!seen.add(m.params));
}

/** Listas de un género o estado de ánimo. */
export async function mood(params: string): Promise<HomeShelf[]> {
  const j = await call("browse", { browseId: "FEmusic_moods_and_genres_category", params });
  const sh = shelvesIn(j);
  if (sh.length) return sh;
  const items = findAll(j, "musicTwoRowItemRenderer").map(twoRow).filter((x): x is HomeItem => !!x);
  return items.length ? [{ title: "Listas", items }] : [];
}

/** Radio de un artista. */
export async function artistRadio(browseId: string): Promise<string | undefined> {
  const j = await call("browse", { browseId });
  const ids = findAll(j, "watchPlaylistEndpoint").map((w) => w.playlistId as string).filter(Boolean);
  return ids.find((p) => p.startsWith("RD")) ?? ids[0];
}

function panelSongs(j: any): Song[] {
  const out: Song[] = [];
  const visit = (o: any) => {
    if (!o || typeof o !== "object") return;
    if (Array.isArray(o)) return o.forEach(visit);
    const r = o.playlistPanelVideoRenderer;
    if (r?.videoId) {
      const by = (r.longBylineText?.runs ?? []).map((x: any) => x.text).filter((t: string) => t.trim() && t.trim() !== "•");
      if (!out.some((s) => s.videoId === r.videoId)) out.push({ videoId: r.videoId, title: text(r.title), artist: by[0] ?? "", album: by[1], thumb: thumb(r), duration: text(r.lengthText) || undefined });
      return;
    }
    Object.values(o).forEach(visit);
  };
  visit(j);
  return out;
}

/** Radio a partir de una canción (lo que suena después en YouTube Music). */
export const radio = async (videoId: string) =>
  panelSongs(await call("next", { videoId, playlistId: "RDAMVM" + videoId, params: "wAEB", isAudioOnly: true, enablePersistentPlaylistPanel: true }));
/** Todas las canciones de un álbum, lista o mix. */
export const queueOf = async (playlistId: string) =>
  panelSongs(await call("next", { playlistId: playlistId.replace(/^VL/, ""), isAudioOnly: true, enablePersistentPlaylistPanel: true }));
export async function suggestions(q: string): Promise<string[]> {
  const j = await call("music/get_search_suggestions", { input: q });
  const out: string[] = [];
  const visit = (o: any) => {
    if (!o || typeof o !== "object") return;
    if (Array.isArray(o)) return o.forEach(visit);
    if (o.searchSuggestionRenderer) out.push(text(o.searchSuggestionRenderer.suggestion));
    else Object.values(o).forEach(visit);
  };
  visit(j);
  return out.slice(0, 8);
}
