import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { openUrl } from "@tauri-apps/plugin-opener";
import { expectOffline, offKey, offlineDir, type DownloadDest } from "./offline";
import { createStore, settings, uid } from "./store";

let port: number | null = null;
// Clave al azar de cada arranque que el proxy local exige en cada URL (sin ella, otras webs podrían usarlo).
let key = "";
export async function proxyPort() {
  if (port == null) [port, key] = await Promise.all([invoke<number>("proxy_port"), invoke<string>("proxy_key")]);
  return port;
}

/** URL que pasa por el proxy local (CORS, Referer y cabeceras extra). */
export async function proxied(url: string, headers?: Record<string, string>) {
  const p = await proxyPort();
  const q = new URLSearchParams({ k: key, u: url });
  if (headers && Object.keys(headers).length) {
    const ref = headers.Referer || headers.referer;
    if (ref) q.set("r", ref);
    q.set("h", JSON.stringify(headers));
  }
  return `http://127.0.0.1:${p}/p?${q}`;
}

/** Llamar después de `await proxyPort()`, que es quien trae la clave. */
export function proxiedSync(port: number, url: string, headers: Record<string, string>) {
  const q = new URLSearchParams({ k: key, u: url, h: JSON.stringify(headers) });
  if (headers.Referer) q.set("r", headers.Referer);
  return `http://127.0.0.1:${port}/p?${q}`;
}

export const openExternal = (url: string) => openUrl(url);

// ---------- Descargas ----------

export type Stage = "queued" | "downloading" | "extracting" | "moving" | "scanning" | "done" | "error" | "cancelled";

export interface DownloadItem {
  id: string;
  title: string;
  fileName: string;
  poster?: string;
  stage: Stage;
  received: number;
  total?: number;
  speed: number;
  message?: string;
  path?: string;
  started: number;
}

export const downloads = createStore<{ items: DownloadItem[] }>("jw.downloads", { items: [] });

// Al abrir, lo que quedó a medias se marca como interrumpido.
downloads.set((s) => ({
  items: s.items.map((d) => (["done", "error", "cancelled"].includes(d.stage) ? d : { ...d, stage: "error", message: "Interrumpida al cerrar la app" })),
}));

listen<{ id: string; stage: Stage; received: number; total?: number; speed: number; message?: string; path?: string }>("download://progress", (e) => {
  const p = e.payload;
  downloads.set((s) => ({ items: s.items.map((d) => (d.id === p.id ? { ...d, ...p, total: p.total ?? d.total } : d)) }));
});

export interface SeriesMeta { name: string; imageUrl?: string; description?: string; genre?: string[]; imageReferer?: string }

/** Número de episodio de un nombre ("Episodio 12", "Cap. 7", "12.5"…), sin ceros a la izquierda. */
export function episodeLabel(name: string): string | null {
  const m = name.match(/(?:ep(?:isod(?:e|io))?|cap(?:[ií]tulo)?|#)\s*\.?\s*(\d+(?:[.,]\d+)?)/i) || name.match(/(\d+(?:[.,]\d+)?)(?!.*\d)/);
  if (!m) return null;
  const n = m[1].replace(",", ".");
  return n.includes(".") ? String(Number(n)) : String(Number.parseInt(n, 10));
}

export type JustSetKind =
  | { anime: { series: string; adult: boolean; season?: number } }
  | { series: { series: string; season: number } }
  | { movie: string }
  | { jav: string };

const clean = (s: string) => s.replace(/[<>:"/\\|?*]/g, " ").replace(/\s+/g, " ").trim();

/**
 * Descarga con las rutas que ordena JustSet (dentro de Importar):
 * JustWatch/Anime/<JustWatch|JustWatch Hentai>/<Serie>[/Season T]/Episodio N, JustWatch/Series/<Serie>/Season T/Episodio N,
 * JustWatch/Películas/<T>/<T> y JustWatch/JAV/<T>/<T>, con cover.jpg y metadata.json.
 * Si JustSet está desactivado en Ajustes, usa las carpetas de antes.
 */
export async function startJustSet(opts: { url: string; kind: JustSetKind; episode?: string; meta: SeriesMeta; poster?: string; headers?: Record<string, string>; dest?: DownloadDest; source?: string }) {
  const s = settings.get();
  const k = opts.kind;
  const dest = opts.dest ?? s.downloadDest ?? "server";
  const ext = /\.mkv(\?|$)/i.test(opts.url) ? "mkv" : "mp4";
  const name = "anime" in k ? k.anime.series : "series" in k ? k.series.series : "movie" in k ? k.movie : k.jav;
  const n = opts.episode ? episodeLabel(opts.episode) : null;
  const isEp = "anime" in k || "series" in k;
  if (isEp && !n) throw new Error(`No encontré el número de «${opts.episode ?? ""}», así que JustSet no podría ordenarlo.`);
  if (dest === "device") {
    // A este equipo: Descargados/<Fuente - Serie>/Episodio N.mp4 (con su portada), para verlo sin internet.
    const t = { title: name, source: opts.source ?? "Just-Play", manga: false, adult: "jav" in k || ("anime" in k && k.anime.adult), name: isEp ? `Episodio ${n}` : clean(name) };
    const id = await startDownload({
      url: opts.url, title: isEp ? `${name} · Episodio ${n}` : name, fileName: `${t.name}.${ext}`, poster: opts.poster, headers: opts.headers,
      subfolder: offKey(t), metaSubfolder: offKey(t), meta: opts.meta, toDir: await offlineDir(),
    });
    expectOffline(id, t);
    return id;
  }
  if (!s.justset) {
    const nm = isEp ? `${name} - ${opts.episode}` : name;
    const sub = "anime" in k ? `Anime/${name}` : "series" in k ? `Series/${name}/Season ${k.series.season}` : "jav" in k ? "JAV" : `Películas/${name}`;
    return startDownload({ url: opts.url, title: nm, fileName: fileNameFor(nm, opts.url), poster: opts.poster, headers: opts.headers, subfolder: sub });
  }
  let base: string;
  let folder: string;
  if ("anime" in k) {
    base = `JustWatch/Anime/${k.anime.adult ? "JustWatch Hentai" : "JustWatch"}/${clean(name)}`;
    folder = k.anime.season ? `${base}/Season ${k.anime.season}` : base;
  } else if ("series" in k) {
    base = `JustWatch/Series/${clean(name)}`;
    folder = `${base}/Season ${k.series.season}`;
  } else {
    base = folder = `JustWatch/${"movie" in k ? "Películas" : "JAV"}/${clean(name)}`;
  }
  return startDownload({
    url: opts.url,
    title: isEp ? `${name} · Episodio ${n}` : name,
    fileName: isEp ? `Episodio ${n}.${ext}` : `${clean(name)}.${ext}`,
    poster: opts.poster,
    headers: opts.headers,
    subfolder: folder,
    metaSubfolder: base,
    meta: opts.meta,
  });
}

export async function startDownload(opts: { url: string; title: string; fileName: string; poster?: string; headers?: Record<string, string>; subfolder?: string; meta?: SeriesMeta; metaSubfolder?: string; toDir?: string }) {
  const s = settings.get();
  const local = !!opts.toDir;
  if (!local && !s.importDir) throw new Error("Primero elija la carpeta de importación en Ajustes → Descargas.");
  const id = uid();
  downloads.set((st) => ({
    items: [{ id, title: opts.title, fileName: opts.fileName, poster: opts.poster, stage: "queued", received: 0, speed: 0, started: Date.now() }, ...st.items],
  }));
  await invoke("start_download", {
    req: { id, url: opts.url, fileName: opts.fileName, referer: opts.headers?.Referer, subfolder: opts.subfolder, meta: opts.meta ?? null, metaSubfolder: opts.metaSubfolder ?? null },
    cfg: local
      // A este equipo: se queda tal cual en Descargados, sin descomprimir, mover ni avisar a Jellyfin.
      ? { importDir: opts.toDir, libraryDir: null, justset: true, extract: false, deleteArchive: false, moveVideos: false, sevenZip: null, jellyfinUrl: null, jellyfinKey: null }
      : {
          importDir: s.importDir,
          libraryDir: s.libraryDir || null,
          // Con JustSet activo no se descomprime ni se mueve nada: JustSet lo ordena.
          justset: !!s.justset,
          extract: s.justset ? false : s.extract,
          deleteArchive: s.deleteArchive,
          moveVideos: s.justset ? false : s.moveVideos,
          sevenZip: s.sevenZip || null,
          jellyfinUrl: s.jellyfinUrl || null,
          jellyfinKey: s.jellyfinKey || null,
        },
  });
  return id;
}

/** Fuente tal como la entiende JustSet: lo +18 sin "hentai"/"hmanga" en el nombre se marca con " Hentai". */
export const mangaSource = (name: string, adult: boolean) => {
  const n = name.toLowerCase();
  return !adult || n.includes("hentai") || n.startsWith("hmanga") ? clean(name) : `${clean(name)} Hentai`;
};

/** Capítulo de manga como .cbz en Importar/JustWatch/Manga/<Fuente>/<Título>/<Capítulo>.cbz (JustSet lo ordena). */
export async function startCbz(opts: { source: string; adult: boolean; title: string; chapter: string; pages: { url: string; headers?: Record<string, string> }[]; meta: SeriesMeta; poster?: string; dest?: DownloadDest }) {
  const s = settings.get();
  const device = (opts.dest ?? s.downloadDest ?? "server") === "device";
  if (!device && !s.importDir) throw new Error("Primero elija la carpeta de importación en Ajustes → Descargas.");
  if (!opts.pages.length) throw new Error("El capítulo no tiene páginas.");
  const id = uid();
  const fileName = `${clean(opts.chapter) || "Capítulo"}.cbz`;
  downloads.set((st) => ({
    items: [{ id, title: `${opts.title} · ${opts.chapter}`, fileName, poster: opts.poster, stage: "queued", received: 0, total: opts.pages.length, speed: 0, started: Date.now() }, ...st.items],
  }));
  if (device) {
    // A este equipo: las páginas sueltas en Descargados/<Fuente - Título>/<Capítulo>/, para leer sin internet.
    const t = { title: opts.title, source: opts.source, manga: true, adult: opts.adult, name: opts.chapter };
    expectOffline(id, t);
    await invoke("start_cbz", {
      req: { id, pages: opts.pages.map((p) => ({ url: p.url, headers: p.headers ?? {} })), fileName, subfolder: offKey(t), meta: opts.meta, asFolder: true },
      importDir: await offlineDir(),
    });
    return id;
  }
  await invoke("start_cbz", {
    req: { id, pages: opts.pages.map((p) => ({ url: p.url, headers: p.headers ?? {} })), fileName, subfolder: `JustWatch/Manga/${mangaSource(opts.source, opts.adult)}/${clean(opts.title)}`, meta: opts.meta },
    importDir: s.importDir,
  });
  return id;
}

export const cancelDownload = (id: string) => invoke("cancel_download", { id });
export const jellyfinTest = (url: string, key: string) => invoke<{ ServerName: string; Version: string }>("jellyfin_test", { url, key });
export const jellyfinScan = (url: string, key: string) => invoke("jellyfin_scan", { url, key });
export const checkFolder = (path: string) => invoke<boolean>("check_folder", { path });

export function fileNameFor(title: string, url: string, fallbackExt = "mp4") {
  const clean = new URL(url).pathname.split("/").pop() || "";
  const ext = clean.includes(".") ? clean.split(".").pop()!.toLowerCase() : fallbackExt;
  const safe = title.replace(/[<>:"/\\|?*]/g, " ").replace(/\s+/g, " ").trim();
  return `${safe}.${["m3u8", "php"].includes(ext) ? fallbackExt : ext}`;
}

export const fmtBytes = (n?: number) => {
  if (!n) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.min(u.length - 1, Math.floor(Math.log(n) / Math.log(1024)));
  return `${(n / 1024 ** i).toFixed(i > 1 ? 1 : 0)} ${u[i]}`;
};
