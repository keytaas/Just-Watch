import { fetch } from "@tauri-apps/plugin-http";
import type { SourceConfig } from "./store";
import { davCategories, davHeaders, davItems, jfCategories, jfDetail, jfItems, stCategories, stDetail, stItems } from "./moresources";

export type Kind = "live" | "movie" | "series";
export type SectionId = "anime" | "hentai" | "jav" | "manga" | "movies" | "series" | "live" | "other";

export interface Category {
  sourceId: string;
  kind: Kind;
  id: string;
  name: string;
}

export interface Item {
  sourceId: string;
  kind: Kind;
  id: string;
  name: string;
  poster?: string;
  categoryId?: string;
  rating?: string;
  added?: number;
  /** Para M3U y canales: URL directa. */
  url?: string;
  ext?: string;
}

export interface Episode {
  id: string;
  title: string;
  season: number;
  number: number;
  url: string;
  plot?: string;
  poster?: string;
}

export interface Detail {
  plot?: string;
  genre?: string;
  year?: string;
  cast?: string;
  backdrop?: string;
  seasons?: Record<number, Episode[]>;
}

export const SECTIONS: { id: SectionId; title: string; subtitle: string; colors: [string, string] }[] = [
  { id: "anime", title: "Anime", subtitle: "Series y películas de anime", colors: ["#618cff", "#9e59ff"] },
  { id: "hentai", title: "Hentai", subtitle: "Anime +18", colors: ["#ff4d80", "#d926bf"] },
  { id: "jav", title: "JAV", subtitle: "Películas japonesas +18", colors: ["#ff7a59", "#e0287a"] },
  { id: "manga", title: "Manga", subtitle: "Manga, manhwa y doujin", colors: ["#ffa040", "#ff5959"] },
  { id: "movies", title: "Películas", subtitle: "Todo el cine", colors: ["#f2404d", "#8c1a59"] },
  { id: "series", title: "Series", subtitle: "Temporadas completas", colors: ["#33ccb3", "#2673d9"] },
  { id: "live", title: "TV en vivo", subtitle: "Canales en directo", colors: ["#4dd973", "#1a8c80"] },
  { id: "other", title: "Otros", subtitle: "Lo que no encaja en otro lado", colors: ["#8c8ca6", "#4d4d6b"] },
];

const has = (name: string, words: string[]) => words.some((w) => new RegExp(`(^|[^a-z0-9])${w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}([^a-z0-9]|$)`, "i").test(name));

/** Igual que SectionClassifier de iOS, con JAV aparte. */
export function classify(cat: Category, overrides: Record<string, string>): SectionId {
  const o = overrides[`${cat.sourceId}:${cat.kind}:${cat.id}`];
  if (o) return o as SectionId;
  const n = cat.name.toLowerCase();
  if (has(n, ["jav", "japan adult", "av idol", "censored", "fc2", "caribbeancom", "1pondo"])) return "jav";
  if (/^h[\s_-]*(fotos|videos|vídeos|anime|manga|doujin)\b|^h$/i.test(n)) return "hentai";
  if (has(n, ["hentai", "xxx", "adult", "+18", "18+", "porn", "uncensored", "sin censura", "erotic", "erótic", "h-anime", "hanime"]) && !n.includes("adult swim")) return "hentai";
  if (["manga", "manhwa", "manhua", "comic", "cómic", "webtoon", "doujin"].some((w) => n.includes(w))) return "manga";
  if (has(n, ["anime", "animé", "crunchyroll", "funimation", "donghua", "japon", "japan", "otaku", "shonen", "isekai", "ova", "ona"])) return "anime";
  return cat.kind === "live" ? "live" : cat.kind === "movie" ? "movies" : "series";
}

// ---------- Xtream Codes ----------

export function root(server: string) {
  let s = server.trim();
  if (!/^https?:\/\//i.test(s)) s = "http://" + s;
  for (const m of ["/player_api.php", "/get.php", "/panel_api.php"]) {
    const i = s.indexOf(m);
    if (i >= 0) s = s.slice(0, i);
  }
  return s.replace(/\/+$/, "");
}

async function xapi(src: Extract<SourceConfig, { kind: "xtream" }>, action?: string, extra: Record<string, string> = {}) {
  const q = new URLSearchParams({ username: src.user, password: src.pass, ...(action ? { action } : {}), ...extra });
  const r = await fetch(`${root(src.server)}/player_api.php?${q}`, { method: "GET", connectTimeout: 15000 });
  if (!r.ok) throw new Error(`El servidor respondió ${r.status}`);
  return r.json();
}

export async function testXtream(src: Extract<SourceConfig, { kind: "xtream" }>) {
  const info = await xapi(src);
  if (!info?.user_info || info.user_info.auth === 0) throw new Error("Usuario o contraseña incorrectos");
  return info;
}

const cache = new Map<string, Promise<unknown>>();
function memo<T>(key: string, f: () => Promise<T>): Promise<T> {
  if (!cache.has(key)) cache.set(key, f().catch((e) => { cache.delete(key); throw e; }));
  return cache.get(key) as Promise<T>;
}
export const clearCatalogCache = () => cache.clear();

const kindAction: Record<Kind, [string, string]> = {
  live: ["get_live_categories", "get_live_streams"],
  movie: ["get_vod_categories", "get_vod_streams"],
  series: ["get_series_categories", "get_series"],
};

export function categories(src: SourceConfig, kind: Kind): Promise<Category[]> {
  return memo(`cats:${src.id}:${kind}`, async () => {
    if (src.kind === "m3u") {
      const { cats } = await m3u(src);
      return cats.filter((c) => c.kind === kind);
    }
    if (src.kind === "jellyfin") return jfCategories(src, kind);
    if (src.kind === "stremio") return stCategories(src, kind);
    if (src.kind === "webdav") return davCategories(src, kind);
    const list = (await xapi(src, kindAction[kind][0])) as { category_id: string; category_name: string }[];
    return (list || []).map((c) => ({ sourceId: src.id, kind, id: String(c.category_id), name: c.category_name }));
  });
}

export function items(src: SourceConfig, kind: Kind, categoryId?: string): Promise<Item[]> {
  return memo(`items:${src.id}:${kind}:${categoryId ?? "*"}`, async () => {
    if (src.kind === "m3u") {
      const { items } = await m3u(src);
      return items.filter((i) => i.kind === kind && (!categoryId || i.categoryId === categoryId));
    }
    if (src.kind !== "xtream") {
      if (!categoryId) {
        const cats = await categories(src, kind);
        return (await Promise.all(cats.slice(0, 6).map((c) => items(src, kind, c.id)))).flat();
      }
      if (src.kind === "jellyfin") return jfItems(src, categoryId);
      if (src.kind === "stremio") return stItems(src, categoryId);
      return davItems(src, categoryId);
    }
    const list = (await xapi(src, kindAction[kind][1], categoryId ? { category_id: categoryId } : {})) as Record<string, unknown>[];
    return (list || []).map((x) => ({
      sourceId: src.id,
      kind,
      id: String(kind === "series" ? x.series_id : x.stream_id),
      name: String(x.name ?? ""),
      poster: (x.stream_icon || x.cover || undefined) as string | undefined,
      categoryId: String(x.category_id ?? ""),
      rating: x.rating ? String(x.rating) : undefined,
      added: Number(x.added || x.last_modified || 0),
      ext: (x.container_extension as string) || undefined,
    }));
  });
}

/** Cabeceras que necesita el reproductor (WebDAV pide usuario y contraseña). */
export function playHeaders(src: SourceConfig | undefined): Record<string, string> | undefined {
  return src?.kind === "webdav" ? davHeaders(src) : undefined;
}

export function streamUrl(src: SourceConfig, item: Item, live = item.kind === "live"): string {
  if (src.kind !== "xtream" || item.url) return item.url ?? "";
  const r = root(src.server);
  if (live) return `${r}/live/${src.user}/${src.pass}/${item.id}.m3u8`;
  return `${r}/movie/${src.user}/${src.pass}/${item.id}.${item.ext || "mp4"}`;
}

export async function detail(src: SourceConfig, item: Item): Promise<Detail> {
  if (src.kind === "jellyfin") return jfDetail(src, item);
  if (src.kind === "stremio") return stDetail(src, item);
  if (src.kind !== "xtream" || item.kind === "live") return {};
  if (item.kind === "movie") {
    const d = await xapi(src, "get_vod_info", { vod_id: item.id });
    const i = d?.info || {};
    return { plot: i.plot || i.description, genre: i.genre, year: i.releasedate || i.year, cast: i.cast, backdrop: i.backdrop_path?.[0] || i.cover_big };
  }
  const d = await xapi(src, "get_series_info", { series_id: item.id });
  const i = d?.info || {};
  const r = root(src.server);
  const seasons: Record<number, Episode[]> = {};
  for (const [s, eps] of Object.entries((d?.episodes || {}) as Record<string, Record<string, unknown>[]>)) {
    seasons[Number(s)] = eps.map((e) => {
      const info = (e.info || {}) as Record<string, string>;
      return {
        id: String(e.id),
        title: String(e.title || `Episodio ${e.episode_num}`),
        season: Number(s),
        number: Number(e.episode_num),
        url: `${r}/series/${src.user}/${src.pass}/${e.id}.${e.container_extension || "mp4"}`,
        plot: info.plot,
        poster: info.movie_image,
      };
    });
  }
  return { plot: i.plot, genre: i.genre, year: i.releaseDate || i.year, cast: i.cast, backdrop: i.backdrop_path?.[0] || i.cover, seasons };
}

// ---------- M3U ----------

function m3u(src: Extract<SourceConfig, { kind: "m3u" }>) {
  return memo(`m3u:${src.id}`, async () => {
    const r = await fetch(src.url, { method: "GET" });
    const text = await r.text();
    const cats = new Map<string, Category>();
    const out: Item[] = [];
    let meta: { name: string; logo?: string; group: string } | null = null;
    for (const raw of text.split(/\r?\n/)) {
      const line = raw.trim();
      if (line.startsWith("#EXTINF")) {
        const attr = (k: string) => line.match(new RegExp(`${k}="([^"]*)"`))?.[1];
        meta = { name: line.slice(line.lastIndexOf(",") + 1).trim() || attr("tvg-name") || "Sin nombre", logo: attr("tvg-logo"), group: attr("group-title") || "Sin grupo" };
      } else if (line && !line.startsWith("#") && meta) {
        const lower = line.toLowerCase();
        const kind: Kind = /\/movie\//.test(lower) || /\.(mp4|mkv|avi)(\?|$)/.test(lower) ? (/\/series\//.test(lower) ? "series" : "movie") : /\/series\//.test(lower) ? "series" : "live";
        const k = kind === "series" ? "movie" : kind; // los episodios sueltos de M3U se tratan como vídeos
        const cid = `${k}:${meta.group}`;
        if (!cats.has(cid)) cats.set(cid, { sourceId: src.id, kind: k, id: cid, name: meta.group });
        out.push({ sourceId: src.id, kind: k, id: String(out.length), name: meta.name, poster: meta.logo, categoryId: cid, url: line });
        meta = null;
      }
    }
    return { cats: [...cats.values()], items: out };
  });
}
