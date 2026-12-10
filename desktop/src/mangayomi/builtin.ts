import { fetch } from "@tauri-apps/plugin-http";
import { createStore } from "../lib/store";
import type { ExtInfo } from "./runtime";
import mangadexCode from "./mangadex.js?raw";

// Las fuentes no vienen dentro de la app: se descargan de un repositorio privado de GitHub
// (carpetas anime/, jav/ y manga/ con extensiones Mangayomi JS, más _shared.js) usando un token de solo lectura.

export type ExtCategory = "anime" | "hentai" | "jav" | "manga";

export interface BuiltinExt extends ExtInfo {
  code: string;
  category: ExtCategory;
  builtin: true;
}

interface RepoState {
  url: string;
  token: string;
  files: Record<string, { sha: string; code: string }>;
  lastSync: number;
  status: string;
}

export const privRepo = createStore<RepoState>("jw.privrepo", { url: "", token: "", files: {}, lastSync: 0, status: "" });

/** Extensiones descargadas, listas para instalar en el entorno aislado. */
/** MangaDex viene dentro de la app (es público y sin +18), como en el iPhone. */
function bundled(): BuiltinExt[] {
  const m = mangadexCode.match(/const mangayomiSources = (\[[\s\S]*?\]);/);
  if (!m) return [];
  const src = JSON.parse(m[1])[0] as ExtInfo;
  return [{ ...src, sourceCodeLanguage: 1, sourceCodeUrl: "", code: mangadexCode, category: "manga", builtin: true as const, repo: "Just-Play" }];
}

export function builtins(): BuiltinExt[] {
  const { files } = privRepo.get();
  const shared = files["_shared.js"]?.code ?? "";
  const repo: BuiltinExt[] = Object.entries(files).flatMap(([path, f]) => {
    const parts = path.split("/");
    if (parts.length !== 2 || !path.endsWith(".js")) return [];
    const m = f.code.match(/const mangayomiSources = (\[[\s\S]*?\]);/);
    if (!m) return [];
    let src: ExtInfo;
    try { src = JSON.parse(m[1])[0]; } catch { return []; }
    const folder = parts[0];
    const category: ExtCategory = folder === "manga" ? "manga" : folder === "jav" ? "jav" : src.isNsfw ? "hentai" : "anime";
    return [{ ...src, sourceCodeLanguage: 1, sourceCodeUrl: "", code: `${shared}\n${f.code}`, category, builtin: true as const, repo: "privado" }];
  });
  // Si el repo privado ya trae la misma fuente (MangaDex), manda la del repo, que se actualiza sin compilar.
  const ids = new Set(repo.map((x) => String(x.id)));
  return bundled().filter((b) => !ids.has(String(b.id))).concat(repo);
}

/** Acepta https://github.com/dueño/repo, …/tree/rama/carpeta o dueño/repo. */
export function parseRepo(raw: string) {
  let s = raw.trim().replace(/^https?:\/\//, "").replace(/^www\./, "").replace(/^github\.com\//, "").replace(/\.git$/, "");
  const p = s.split("/").filter(Boolean);
  if (p.length < 2) return null;
  const tree = p.length >= 4 && p[2] === "tree";
  return { owner: p[0], repo: p[1], ref: tree ? p[3] : undefined, path: tree ? p.slice(4).join("/") : "" };
}

async function gh(path: string, token: string, raw = false) {
  const r = await fetch(`https://api.github.com/${path}`, {
    method: "GET",
    headers: { Authorization: `Bearer ${token}`, Accept: raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28" },
  });
  if (r.status === 401) throw new Error("GitHub rechazó el token (401). Revise que no haya caducado.");
  if (r.status === 403) throw new Error("El token no tiene permiso de lectura del contenido (403).");
  if (r.status === 404) throw new Error("No encontré el repositorio (404). Revise la dirección y que el token tenga acceso a él.");
  if (!r.ok) throw new Error(`GitHub respondió ${r.status}`);
  return r;
}

let running: Promise<void> | null = null;

/** Descarga solo lo que cambió. Llama a onDone para recargar las extensiones instaladas. */
export function syncRepo(onDone: () => void): Promise<void> {
  if (running) return running;
  running = (async () => {
    const st = privRepo.get();
    const t = parseRepo(st.url);
    if (!t || !st.token) { privRepo.set({ status: "Falta la dirección del repositorio o el token." }); return; }
    privRepo.set({ status: "Buscando extensiones…" });
    try {
      const ref = t.ref ?? ((await (await gh(`repos/${t.owner}/${t.repo}`, st.token)).json()) as { default_branch: string }).default_branch;
      const tree = ((await (await gh(`repos/${t.owner}/${t.repo}/git/trees/${encodeURIComponent(ref)}?recursive=1`, st.token)).json()) as { tree: { path: string; sha: string; type: string }[] }).tree;
      const prefix = t.path ? t.path.replace(/\/?$/, "/") : "";
      const blobs = tree.filter((e) => e.type === "blob" && e.path.startsWith(prefix));
      const first = blobs.map((b) => b.path.match(/^(.*?)(anime|jav|manga)\/[^/]+\.js$/)).find(Boolean);
      if (!first) throw new Error("No encontré carpetas anime/, jav/ o manga/ con extensiones .js en ese repositorio.");
      const base = first[1];
      const wanted = blobs.filter((b) => {
        if (!b.path.startsWith(base)) return false;
        const rel = b.path.slice(base.length);
        return rel === "_shared.js" || /^(anime|jav|manga)\/[^/]+\.js$/.test(rel);
      });
      const files: RepoState["files"] = {};
      let changed = 0;
      for (const b of wanted) {
        const rel = b.path.slice(base.length);
        const old = st.files[rel];
        if (old && old.sha === b.sha) { files[rel] = old; continue; }
        privRepo.set({ status: `Descargando ${rel}…` });
        const path = b.path.split("/").map(encodeURIComponent).join("/");
        const code = await (await gh(`repos/${t.owner}/${t.repo}/contents/${path}?ref=${encodeURIComponent(ref)}`, st.token, true)).text();
        files[rel] = { sha: b.sha, code };
        changed++;
      }
      changed += Object.keys(st.files).filter((k) => !files[k]).length;
      privRepo.set({ files, lastSync: Date.now() });
      onDone();
      const n = builtins().length;
      privRepo.set({ status: changed ? `${changed} archivos actualizados · ${n} extensiones` : `Todo al día · ${n} extensiones` });
    } catch (e) {
      privRepo.set({ status: e instanceof Error ? e.message : String(e) });
    }
  })().finally(() => { running = null; });
  return running;
}

export function disconnectRepo(onDone: () => void) {
  privRepo.set({ url: "", token: "", files: {}, lastSync: 0, status: "" });
  onDone();
}
