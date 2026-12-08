import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { openUrl } from "@tauri-apps/plugin-opener";
import { createStore, settings, uid } from "./store";

let port: number | null = null;
export async function proxyPort() {
  if (port == null) port = await invoke<number>("proxy_port");
  return port;
}

/** URL que pasa por el proxy local (CORS, Referer y cabeceras extra). */
export async function proxied(url: string, headers?: Record<string, string>) {
  const p = await proxyPort();
  const q = new URLSearchParams({ u: url });
  if (headers && Object.keys(headers).length) {
    const ref = headers.Referer || headers.referer;
    if (ref) q.set("r", ref);
    q.set("h", JSON.stringify(headers));
  }
  return `http://127.0.0.1:${p}/p?${q}`;
}

export function proxiedSync(port: number, url: string, headers: Record<string, string>) {
  const q = new URLSearchParams({ u: url, h: JSON.stringify(headers) });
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

export async function startDownload(opts: { url: string; title: string; fileName: string; poster?: string; headers?: Record<string, string>; subfolder?: string }) {
  const s = settings.get();
  if (!s.importDir) throw new Error("Primero elija la carpeta de importación en Ajustes → Descargas.");
  const id = uid();
  downloads.set((st) => ({
    items: [{ id, title: opts.title, fileName: opts.fileName, poster: opts.poster, stage: "queued", received: 0, speed: 0, started: Date.now() }, ...st.items],
  }));
  await invoke("start_download", {
    req: { id, url: opts.url, fileName: opts.fileName, referer: opts.headers?.Referer, subfolder: opts.subfolder },
    cfg: {
      importDir: s.importDir,
      libraryDir: s.libraryDir || null,
      extract: s.extract,
      deleteArchive: s.deleteArchive,
      moveVideos: s.moveVideos,
      sevenZip: s.sevenZip || null,
      jellyfinUrl: s.jellyfinUrl || null,
      jellyfinKey: s.jellyfinKey || null,
    },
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
