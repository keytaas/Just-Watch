import { dataSaverOn } from "../lib/datasaver";
import { invoke } from "@tauri-apps/api/core";
import { fetch } from "@tauri-apps/plugin-http";
import { createStore, settings } from "../lib/store";
import { builtins, disconnectRepo, privRepo, syncRepo } from "./builtin";
import sandboxHtml from "./ext-sandbox.html?raw";

/** Entrada de un índice de extensiones de Mangayomi (anime_index.json / index.json). */
export interface ExtInfo {
  id: number;
  name: string;
  lang: string;
  baseUrl: string;
  apiUrl?: string;
  iconUrl?: string;
  isNsfw?: boolean;
  isManga?: boolean;
  itemType?: number; // 0 manga, 1 anime, 2 novela
  sourceCodeLanguage?: number; // 0 Dart, 1 JavaScript
  sourceCodeUrl: string;
  version: string;
  dateFormat?: string;
  dateFormatLocale?: string;
  repo?: string;
}

export interface Installed extends ExtInfo {
  code: string;
  prefs: Record<string, unknown>;
  builtin?: boolean;
  category?: "anime" | "hentai" | "jav" | "manga";
}

export interface MItem { name: string; imageUrl?: string; link: string }
export interface MPage { list: MItem[]; hasNextPage: boolean }
export interface MChapter { name: string; url: string; scanlator?: string; dateUpload?: string }
export interface MDetail { title?: string; name?: string; description?: string; author?: string; genre?: string[]; status?: number; imageUrl?: string; chapters?: MChapter[]; episodes?: MChapter[]; link?: string }
export interface MVideo { url: string; originalUrl?: string; quality: string; headers?: Record<string, string>; subtitles?: { file: string; label: string }[] }
/** Página de manga. Con `lazy`, `url` es la página HTML de la fuente: la imagen sale de getImageUrl al llegar a ella. */
export type MPageImg = string | { url: string; headers?: Record<string, string>; lazy?: boolean };
export type PageRef = { url: string; headers?: Record<string, string>; lazy?: boolean };
export const pageRef = (p: MPageImg): PageRef => (typeof p === "string" ? { url: p } : p);

export const extStore = createStore<{ installed: Record<string, Installed> }>("jw.mangayomi", { installed: {} });

export const isAnime = (e: ExtInfo) => e.itemType === 1 || e.isManga === false;

/** Apartado donde se muestra una extensión. */
export const categoryOf = (e: Installed): "anime" | "hentai" | "jav" | "manga" =>
  e.category ?? (isAnime(e) ? (e.isNsfw ? "hentai" : "anime") : "manga");

// Las del repo privado se recargan en cada arranque y tras sincronizar; se conservan sus opciones.
export function reloadBuiltins() {
  extStore.set((s) => {
    const installed = { ...s.installed };
    for (const id of Object.keys(installed)) if (installed[id].builtin) { delete installed[id]; loaded.delete(id); }
    for (const b of builtins()) installed[String(b.id)] = { ...b, prefs: s.installed[String(b.id)]?.prefs ?? {} };
    return { installed };
  });
}
export const syncPrivate = () => syncRepo(reloadBuiltins);
export const disconnectPrivate = () => disconnectRepo(reloadBuiltins);
export { privRepo };

// --- Filtro obligatorio (vive en la app, no en las fuentes): nada de contenido sexual con menores. ---
const JW_BLOCK = /loli|shota|toddler|child|kodomo|\bniñ[oa]s?\b|\binfantil\b|\bkids?\b/i;
export const jwBlocked = (...t: (string | undefined | null)[]) => t.some((x) => !!x && JW_BLOCK.test(x));
const cleanPage = (p: MPage): MPage => ({ ...p, list: (p.list ?? []).filter((i) => !jwBlocked(i.name, i.link)) });
async function cleanDetail(p: Promise<MDetail>, url: string): Promise<MDetail> {
  const d = await p;
  if (jwBlocked(d.name, d.title, d.description, (d.genre ?? []).join(" "), url)) throw new Error("Contenido bloqueado por el filtro de Just-Play.");
  return d;
}

export async function fetchRepo(url: string): Promise<ExtInfo[]> {
  const r = await fetch(url, { method: "GET" });
  if (!r.ok) throw new Error(`${url} → ${r.status}`);
  const list = (await r.json()) as ExtInfo[];
  return list.map((e) => ({ ...e, repo: url }));
}

export async function fetchAllRepos() {
  const results = await Promise.allSettled(settings.get().extRepos.map(fetchRepo));
  const exts = results.flatMap((r) => (r.status === "fulfilled" ? r.value : []));
  const errors = results.flatMap((r, i) => (r.status === "rejected" ? [`${settings.get().extRepos[i]}: ${r.reason}`] : []));
  return { exts, errors };
}

export async function install(e: ExtInfo) {
  if (e.sourceCodeLanguage === 0) throw new Error("Esta extensión está escrita en Dart y solo funciona dentro de Mangayomi.");
  const r = await fetch(e.sourceCodeUrl, { method: "GET" });
  if (!r.ok) throw new Error(`No se pudo descargar (${r.status})`);
  const code = await r.text();
  const prev = extStore.get().installed[String(e.id)];
  extStore.set((s) => ({ installed: { ...s.installed, [String(e.id)]: { ...e, code, prefs: prev?.prefs ?? {} } } }));
  loaded.delete(String(e.id));
}

export function uninstall(id: string) {
  extStore.set((s) => {
    const { [id]: _, ...rest } = s.installed;
    return { installed: rest };
  });
  loaded.delete(id);
}

// ---------- Puente con el iframe aislado ----------

let frame: HTMLIFrameElement | null = null;
let ready: Promise<void> | null = null;
let seq = 0;
const calls = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
const loaded = new Map<string, Promise<{ prefs: any[]; filters: any[] }>>();

function ensureFrame() {
  if (ready) return ready;
  ready = new Promise<void>((resolve, reject) => {
    frame = document.createElement("iframe");
    frame.setAttribute("sandbox", "allow-scripts");
    frame.style.display = "none";
    // El entorno va incrustado (srcdoc) en vez de cargarse como archivo: en Windows el iframe aislado
    // no siempre podía abrir la página de la app y las fuentes se quedaban cargando para siempre.
    frame.srcdoc = sandboxHtml;
    let done = false;
    const ping = window.setInterval(() => frame?.contentWindow?.postMessage({ type: "ping" }, "*"), 400);
    const fail = window.setTimeout(() => {
      if (done) return;
      clearInterval(ping);
      ready = null;
      frame?.remove();
      reject(new Error("No se pudo arrancar el entorno de las extensiones."));
    }, 12000);
    window.addEventListener("message", async (ev) => {
      if (!frame || ev.source !== frame.contentWindow) return;
      const m = ev.data || {};
      if (m.type === "ready") {
        if (!done) { done = true; clearInterval(ping); clearTimeout(fail); resolve(); }
      } else if (m.type === "result") {
        const c = calls.get(m.callId);
        if (!c) return;
        calls.delete(m.callId);
        m.ok ? c.resolve(m.value) : c.reject(new Error(m.error));
      } else if (m.type === "http") {
        try {
          const res = await invoke("ext_http", { req: m.req });
          frame.contentWindow!.postMessage({ type: "httpres", reqId: m.reqId, res }, "*");
        } catch (e) {
          frame.contentWindow!.postMessage({ type: "httpres", reqId: m.reqId, error: String(e) }, "*");
        }
      } else if (m.type === "prefset") {
        const ext = extStore.get().installed[m.id];
        if (ext) extStore.set((s) => ({ installed: { ...s.installed, [m.id]: { ...ext, prefs: { ...ext.prefs, [m.key]: m.value } } } }));
      }
    });
    document.body.appendChild(frame);
  });
  return ready;
}

function post<T>(msg: Record<string, unknown>, timeout = 45000): Promise<T> {
  return new Promise((resolve, reject) => {
    const callId = ++seq;
    calls.set(callId, { resolve, reject });
    frame!.contentWindow!.postMessage({ ...msg, callId, ds: dataSaverOn() }, "*");
    setTimeout(() => {
      if (calls.delete(callId)) reject(new Error("La extensión tardó demasiado en responder"));
    }, timeout);
  });
}

async function ensureLoaded(id: string) {
  await ensureFrame();
  if (!loaded.has(id)) {
    const e = extStore.get().installed[id];
    if (!e) throw new Error("Extensión no instalada");
    const source = { ...e, code: undefined, prefs: undefined, id: e.id, isManga: !isAnime(e) };
    const p = post<{ prefs: any[]; filters: any[] }>({ type: "load", id, code: e.code, source, prefs: e.prefs });
    p.catch(() => loaded.delete(id));
    loaded.set(id, p);
  }
  return loaded.get(id)!;
}

async function callExt<T>(id: string, method: string, ...args: unknown[]): Promise<T> {
  await ensureLoaded(id);
  return post<T>({ type: "call", id, method, args });
}

export const ext = {
  meta: (id: string) => ensureLoaded(id),
  popular: (id: string, page = 1) => callExt<MPage>(id, "getPopular", page).then(cleanPage),
  latest: (id: string, page = 1) => callExt<MPage>(id, "getLatestUpdates", page).then(cleanPage),
  search: (id: string, q: string, page = 1) => callExt<MPage>(id, "search", q, page, []).then(cleanPage),
  detail: (id: string, url: string) => cleanDetail(callExt<MDetail>(id, "getDetail", url), url),
  videos: (id: string, url: string) => callExt<MVideo[]>(id, "getVideoList", url),
  pages: (id: string, url: string) => callExt<MPageImg[]>(id, "getPageList", url),
  /** La imagen de una página perezosa (getImageUrl de la extensión); las demás ya lo son. */
  async image(id: string, p: PageRef): Promise<PageRef> {
    if (!p.lazy) return p;
    const r = await callExt<MPageImg | null>(id, "getImageUrl", p.url);
    if (!r) throw new Error("La fuente no dio la imagen de esta página");
    const x = pageRef(r);
    return { url: x.url, headers: x.headers ?? p.headers };
  },
  /** Todas las imágenes del capítulo, ya resueltas (para descargarlo entero). */
  async resolvedPages(id: string, url: string): Promise<PageRef[]> {
    const out: PageRef[] = [];
    for (const p of await callExt<MPageImg[]>(id, "getPageList", url)) out.push(await ext.image(id, pageRef(p)));
    return out;
  },
  /** Cabeceras para las imágenes, si la extensión las pide (getHeaders). */
  async imageHeaders(id: string): Promise<Record<string, string> | null> {
    const e = extStore.get().installed[id];
    if (!e) return null;
    // Muchas webs (MangaDex, ManhwaWeb…) solo sirven portadas con su propio Referer: sin él salen en blanco.
    const base = { Referer: e.baseUrl.replace(/\/+$/, "") + "/" };
    if (!e.code.includes("getHeaders(")) return base;
    try { return { ...base, ...(await callExt<Record<string, string>>(id, "getHeaders", e.baseUrl)) }; } catch { return base; }
  },
  setPref(id: string, key: string, value: unknown) {
    const e = extStore.get().installed[id];
    if (!e) return;
    extStore.set((s) => ({ installed: { ...s.installed, [id]: { ...e, prefs: { ...e.prefs, [key]: value } } } }));
    loaded.delete(id);
  },
};

// Al arrancar: cargar lo descargado y, si hace más de 6 horas, buscar actualizaciones.
reloadBuiltins();
{
  const r = privRepo.get();
  if (r.url && r.token && Date.now() - r.lastSync > 6 * 3600 * 1000) setTimeout(() => { syncPrivate(); }, 3000);
}
