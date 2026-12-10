import { convertFileSrc, invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { createStore, library } from "./store";
import { ui } from "./ui";

/** Destino de una descarga: la carpeta Importar del servidor o este equipo («Descargados», para ver sin internet). */
export type DownloadDest = "server" | "device";

export interface OffItem { name: string; path: string; video: boolean; pages?: number; bytes?: number; date: number; seen?: boolean }
export interface OffSeries { key: string; title: string; source: string; manga: boolean; adult: boolean; dir: string; items: OffItem[] }
export interface OffTarget { title: string; source: string; manga: boolean; adult: boolean; name: string }

/** autoDelete: borrar cada episodio o capítulo al terminarlo (cuando se cierra el reproductor o el lector). */
export const offline = createStore<{ series: OffSeries[]; autoDelete?: boolean }>("jw.offline", { series: [] });

const clean = (s: string) => s.replace(/[<>:"/\\|?*]/g, " ").replace(/\s+/g, " ").trim();
export const offKey = (t: { source: string; title: string }) => clean(`${t.source} - ${t.title}`);

let root: Promise<string> | null = null;
export const offlineDir = () => (root ??= invoke<string>("offline_dir"));

/** Descargas en curso que van a Descargados: al terminar se apuntan en la lista. */
const pending = new Map<string, OffTarget>();
export const expectOffline = (id: string, t: OffTarget) => pending.set(id, t);

listen<{ id: string; stage: string; path?: string }>("download://progress", async (e) => {
  const t = pending.get(e.payload.id);
  if (!t || !["done", "error", "cancelled"].includes(e.payload.stage)) return;
  pending.delete(e.payload.id);
  if (e.payload.stage !== "done" || !e.payload.path) return;
  const path = e.payload.path;
  const dir = `${await offlineDir()}/${offKey(t)}`.replace(/\\/g, "/");
  let pages: number | undefined;
  if (t.manga) pages = (await invoke<string[]>("offline_list", { path }).catch(() => [])).length;
  const bytes = await invoke<number>("offline_size", { path }).catch(() => 0);
  const item: OffItem = { name: t.name, path, video: !t.manga, pages, bytes, date: Date.now() };
  offline.set((s) => {
    const key = offKey(t);
    const found = s.series.find((x) => x.key === key);
    if (!found) return { series: [{ key, title: t.title, source: t.source, manga: t.manga, adult: t.adult, dir, items: [item] }, ...s.series] };
    const items = [...found.items.filter((i) => i.name !== t.name), item].sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
    return { series: s.series.map((x) => (x.key === key ? { ...x, items } : x)) };
  });
});

export const isOffline = (t: { source: string; title: string }, name: string) =>
  !!offline.get().series.find((s) => s.key === offKey(t))?.items.some((i) => i.name === name);

export const fileUrl = (path: string) => convertFileSrc(path);
export const offlinePages = (path: string) => invoke<string[]>("offline_list", { path });

export async function removeOffline(s: OffSeries, item?: OffItem) {
  await invoke("offline_remove", { path: item ? item.path : s.dir }).catch(() => {});
  offline.set((st) => ({
    series: st.series
      .map((x) => (x.key !== s.key ? x : { ...x, items: item ? x.items.filter((i) => i.path !== item.path) : [] }))
      .filter((x) => x.items.length),
  }));
}

export const destLabel = (d: DownloadDest) => (d === "server" ? "al servidor" : "a este equipo");

/** Marca como visto o leído (episodio al 90 %, capítulo hasta la última página). */
export function markSeen(path: string) {
  const st = offline.get();
  if (!st.series.some((x) => x.items.some((i) => i.path === path && !i.seen))) return;
  offline.set({ series: st.series.map((x) => ({ ...x, items: x.items.map((i) => (i.path === path ? { ...i, seen: true } : i)) })) });
}

export const seenBytes = (series: OffSeries[]) => series.reduce((n, x) => n + x.items.filter((i) => i.seen).reduce((m, i) => m + (i.bytes ?? 0), 0), 0);

/** Borra todo lo ya visto o leído. */
export async function removeSeen() {
  for (const x of offline.get().series) {
    for (const it of x.items.filter((i) => i.seen)) {
      const cur = offline.get().series.find((y) => y.key === x.key);
      if (cur) await removeOffline(cur, it);
    }
  }
}

// Episodios de Descargados vistos al 90 % (el reproductor los apunta en el historial como «off:<ruta>»).
library.subscribe(() => {
  for (const h of library.get().history) {
    if (h.key.startsWith("off:") && h.duration > 0 && h.position / h.duration >= 0.9) markSeen(h.key.slice(4));
  }
});

// «Borrar al terminar»: al cerrar el reproductor o el lector, se borra lo ya terminado.
let busyView = false;
ui.subscribe(() => {
  const u = ui.get();
  const now = !!u.player || !!u.overlay;
  if (busyView && !now && offline.get().autoDelete) void removeSeen();
  busyView = now;
});
