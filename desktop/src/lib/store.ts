import { useSyncExternalStore } from "react";

/** Almacén reactivo muy pequeño que se guarda en localStorage. */
export function createStore<T extends object>(key: string, initial: T) {
  let state: T = { ...initial, ...(JSON.parse(localStorage.getItem(key) || "null") ?? {}) };
  const listeners = new Set<() => void>();
  const store = {
    get: () => state,
    set(patch: Partial<T> | ((s: T) => Partial<T>)) {
      const p = typeof patch === "function" ? patch(state) : patch;
      state = { ...state, ...p };
      localStorage.setItem(key, JSON.stringify(state));
      listeners.forEach((l) => l());
    },
    subscribe(l: () => void) {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    use(): T {
      return useSyncExternalStore(store.subscribe, store.get);
    },
  };
  return store;
}

export type SourceConfig =
  | { id: string; kind: "xtream"; name: string; server: string; user: string; pass: string }
  | { id: string; kind: "m3u"; name: string; url: string }
  | { id: string; kind: "jellyfin"; name: string; server: string; user: string; pass: string }
  | { id: string; kind: "stremio"; name: string; url: string }
  | { id: string; kind: "webdav"; name: string; server: string; user: string; pass: string; flavor?: "webdav" | "putio" | "torbox" };

export interface Settings {
  sources: SourceConfig[];
  /** Apartado elegido a mano para una categoría: "<sourceId>:<kind>:<catId>" → sección. */
  overrides: Record<string, string>;
  showH: boolean;
  hPin: string;
  importDir: string;
  libraryDir: string;
  extract: boolean;
  deleteArchive: boolean;
  moveVideos: boolean;
  /** Dejar que JustSet ordene: anime/H en Importar/JustWatch/<Fuente>/<Serie>/Episodio N, sin descomprimir ni mover. */
  justset: boolean;
  sevenZip: string;
  jellyfinUrl: string;
  jellyfinKey: string;
  anilistClientId: string;
  anilistToken: string;
  anilistAuto: boolean;
  extRepos: string[];
  showNsfwExt: boolean;
  externalPlayer: string;
  /** Sonidito cósmico al abrir la app. */
  splashSound: boolean;
  /** Ahorro de datos: automático (datos móviles), siempre o nunca. */
  dataSaver: "auto" | "on" | "off";
  /** Pistas preferidas: código de idioma, "off" (sin subtítulos) o "" (lo del vídeo). Tamaño de subtítulos en %. */
  subLang: string;
  audioLang: string;
  subSize: number;
  /** Adónde van las descargas: al servidor (Importar) o a este equipo (Descargados). */
  downloadDest: "server" | "device";
}

export const settings = createStore<Settings>("jw.settings", {
  sources: [],
  overrides: {},
  showH: true,
  hPin: "",
  importDir: "",
  libraryDir: "",
  extract: true,
  deleteArchive: true,
  moveVideos: true,
  justset: true,
  sevenZip: "",
  jellyfinUrl: "",
  jellyfinKey: "",
  anilistClientId: "",
  anilistToken: "",
  anilistAuto: true,
  extRepos: [
    "https://raw.githubusercontent.com/Swakshan/mangayomi-swak-extensions/refs/heads/main/anime_index.json",
    "https://raw.githubusercontent.com/Swakshan/mangayomi-swak-extensions/refs/heads/main/index.json",
  ],
  showNsfwExt: true,
  externalPlayer: "",
  splashSound: true,
  dataSaver: "auto",
  subLang: "",
  audioLang: "",
  subSize: 100,
  downloadDest: "server",
});

export interface WatchEntry {
  key: string;
  title: string;
  subtitle?: string;
  poster?: string;
  position: number;
  duration: number;
  updated: number;
  /** Lo necesario para volver a abrirlo. */
  play: PlayRequest;
}

export interface PlayRequest {
  url: string;
  title: string;
  subtitle?: string;
  poster?: string;
  headers?: Record<string, string>;
  live?: boolean;
  key: string;
  /** Para AniList: título de la serie y número de episodio. */
  anime?: { series: string; episode: number; adult?: boolean; label?: string };
  /** De qué ficha viene (la serie o la fuente integrada): sirve para sincronizar «Continuar viendo» con el iPhone. */
  from?: { item?: import("./catalog").Item; ext?: { extId: string; link: string; name: string; imageUrl?: string } };
}

export interface FavEntry { title: string; poster?: string; ref: unknown; saved?: import("./lists").SavedRef }

export const library = createStore<{ history: WatchEntry[]; favorites: Record<string, FavEntry>; lists: import("./lists").UserList[] }>(
  "jw.library",
  { history: [], favorites: {}, lists: [] },
);

export function saveProgress(p: PlayRequest, position: number, duration: number) {
  if (p.live) return;
  library.set((s) => {
    const rest = s.history.filter((h) => h.key !== p.key);
    const entry: WatchEntry = { key: p.key, title: p.title, subtitle: p.subtitle, poster: p.poster, position, duration, updated: Date.now(), play: p };
    return { history: [entry, ...rest].slice(0, 60) };
  });
}

export const uid = () => Math.random().toString(36).slice(2, 10) + Date.now().toString(36);
