import { categoryOf, extStore } from "../mangayomi/runtime";
import { root, type Item, type Kind } from "./catalog";
import { extRef, favToRef } from "./lists";
import { isRejected, tokenFlags } from "./anilist";
import { jfAniSyncToken, jfForget, jfLogin, jfPlayUrl, jfRebase, jfSyncLoad, jfSyncSave } from "./moresources";
import { createStore, library, settings, type FavEntry, type PlayRequest, type SourceConfig, type WatchEntry } from "./store";
import { errText, ui } from "./ui";

/*
 * Sincronización con el iPhone a través de Jellyfin (el mismo usuario en los dos equipos).
 * Se sincroniza «Continuar viendo» y «Mi lista» de Jellyfin, Xtream y las fuentes integradas.
 *
 * En Jellyfin hay un solo documento, en las preferencias de pantalla propias de la app
 * ("justwatch-sync"), con este formato (el mismo que App/Sources/Sync/SyncCenter.swift):
 *   { v: 1, p: { <clave>: PRec }, f: { <clave>: FRec } }
 * Claves neutras, iguales en los dos equipos:
 *   - fuentes integradas: "ext:<id>:<url>" (la misma que usa la app);
 *   - Jellyfin y Xtream: "<fuente>|<tipo>|<id>" y "<fuente>|ep|<id del episodio>", donde <fuente> es
 *     "jf:<id del usuario de Jellyfin>" o "xt:<usuario de Xtream>" (cada equipo guarda sus fuentes con otro id).
 * Gana el registro con la hora más reciente (`at`, en ms, corregida con la hora del servidor). Lo que el usuario
 * quita se queda 60 días como `gone` para que el otro equipo también lo quite.
 * Los enlaces de Jellyfin y Xtream no viajan (llevan la sesión o la contraseña): cada equipo los rehace con los suyos.
 *
 * Este equipo guarda un diario con su última versión de cada registro (con el id local de la fuente en `sid`).
 */

type Anime = NonNullable<PlayRequest["anime"]>;

/** Un episodio o película de «Continuar viendo». */
interface PRec {
  at: number;
  gone?: true;
  pos: number;
  dur: number;
  t: string;
  s?: string;
  p?: string;
  a?: Anime;
  /** Fuentes integradas: el vídeo y sus cabeceras. */
  u?: string;
  h?: Record<string, string>;
  /** Jellyfin/Xtream: fuente (neutra en Jellyfin, local en el diario), tipo, id, extensión, tipo de Jellyfin y categoría. */
  src?: string;
  sid?: string;
  k?: "movie" | "episode";
  r?: string;
  x?: string;
  ty?: string;
  cat?: string;
  /** La serie (o la ficha de la fuente integrada): id/enlace, título y portada. */
  sr?: string;
  st?: string;
  sp?: string;
}

/** Algo de «Mi lista». */
interface FRec {
  at: number;
  gone?: true;
  t: string;
  p?: string;
  /** +18 */
  n?: boolean;
  src?: string;
  sid?: string;
  k?: Kind;
  r?: string;
  x?: string;
  cat?: string;
  /** Fuentes integradas: id de la extensión, enlace de la ficha y apartado. */
  e?: string;
  l?: string;
  c?: string;
}

interface Doc {
  v: 1;
  p: Record<string, PRec>;
  f: Record<string, FRec>;
  /** Sesión de AniList (token; vacío = cerró sesión), para iniciarla en un equipo y tenerla en el otro. */
  al?: { t: string; at: number };
}

const empty = (): Doc => ({ v: 1, p: {}, f: {} });
const newer = (a?: Doc["al"], b?: Doc["al"]) => (!a ? b : !b ? a : a.at >= b.at ? a : b);

/** Por qué no llegó la sesión de AniList (se enseña en Ajustes › AniList y +18). */
const AL_WHY = {
  none: "Ni el otro equipo ni el plugin Ani-Sync de Jellyfin tienen una sesión de AniList para este usuario.",
  noplugin: "El plugin Ani-Sync no está en su Jellyfin y el otro equipo aún no ha iniciado sesión en AniList.",
  noadmin: "Su usuario de Jellyfin no es administrador, así que no se puede leer la sesión del plugin Ani-Sync.",
};

export const syncState = createStore<{ enabled: boolean; journal: Doc; skew: number; last: number; error: string; alNote: string }>("jw.sync", {
  alNote: "",
  enabled: true,
  journal: empty(),
  skew: 0,
  last: 0,
  error: "",
});
export const syncBusy = createStore<{ busy: boolean }>("jw.sync.busy", { busy: false });

type Jelly = Extract<SourceConfig, { kind: "jellyfin" }>;
type Synced = Extract<SourceConfig, { kind: "jellyfin" | "xtream" }>;

/** Dónde se guarda: la primera fuente Jellyfin o, si no hay, el Jellyfin de «Descargas y Jellyfin» (clave API). */
export function syncHome(): { jf: Jelly; label: string } | null {
  const s = settings.get();
  const jf = s.sources.find((x): x is Jelly => x.kind === "jellyfin");
  if (jf) return { jf, label: jf.name };
  if (s.jellyfinUrl && s.jellyfinKey) {
    return { jf: { id: "jw-sync-home", kind: "jellyfin", name: "Jellyfin", server: s.jellyfinUrl, user: "", pass: s.jellyfinKey }, label: "Jellyfin (clave API)" };
  }
  return null;
}

const now = () => Math.round(Date.now() + syncState.get().skew);
const round1 = (n: number) => Math.round((Number.isFinite(n) ? n : 0) * 10) / 10;
const synced = (sid: string) => settings.get().sources.find((x): x is Synced => x.id === sid && (x.kind === "jellyfin" || x.kind === "xtream"));
const urlExt = (u: string) => u.split(/[?#]/)[0].match(/\.([a-z0-9]{2,5})$/i)?.[1];
const extIdOf = (key: string) => key.slice(4, key.indexOf(":", 4));
const clean = <T>(o: T): T => Object.fromEntries(Object.entries(o as object).filter(([, v]) => v !== undefined && v !== null)) as T;

// ---------- Registros de este equipo ----------

function progressRec(h: WatchEntry, at: number): [string, PRec] | null {
  if (!h.duration || h.play.live) return null;
  const base: PRec = { at, pos: round1(h.position), dur: round1(h.duration), t: h.title, s: h.subtitle, p: h.poster, a: h.play.anime };
  if (h.key.startsWith("ext:")) {
    const o = h.play.from?.ext;
    return [h.key, clean<PRec>({ ...base, u: h.play.url, h: h.play.headers, sr: o?.link, st: o?.name, sp: o?.imageUrl })];
  }
  const [sid, kind, ...rest] = h.key.split(":");
  const id = rest.join(":");
  const src = synced(sid);
  if (!src || !id) return null;
  const it = h.play.from?.item;
  const ty = /\/Audio\//.test(h.play.url) ? "Audio" : undefined;
  if (kind === "ep") {
    return [h.key, clean<PRec>({ ...base, sid, k: "episode", r: id, ty, cat: it?.categoryId, x: src.kind === "xtream" ? urlExt(h.play.url) : undefined, sr: it?.id, st: it?.name, sp: it?.poster })];
  }
  if (kind !== "movie") return null;
  return [h.key, clean<PRec>({ ...base, sid, k: "movie", r: id, ty, cat: it?.categoryId, x: src.kind === "xtream" ? it?.ext ?? urlExt(h.play.url) : undefined })];
}

function favRec(key: string, f: FavEntry, at: number): FRec | null {
  const r = favToRef(key, f);
  if (r.type === "ext" && r.ext) {
    const e = extStore.get().installed[r.ext.extId];
    return clean<FRec>({ at, t: r.title, p: r.poster, n: r.nsfw || undefined, e: r.ext.extId, l: r.ext.link, c: e ? categoryOf(e) : undefined });
  }
  const it = r.item;
  const src = it && synced(it.sourceId);
  if (!it || !src || key !== `${it.sourceId}:${it.kind}:${it.id}`) return null;
  return clean<FRec>({ at, t: r.title, p: r.poster, n: r.nsfw || undefined, sid: it.sourceId, k: it.kind, r: it.id, x: src.kind === "xtream" ? it.ext : undefined, cat: it.categoryId });
}

function setJournal(fn: (j: Doc) => void) {
  const j = syncState.get().journal;
  const next: Doc = { v: 1, p: { ...j.p }, f: { ...j.f }, al: j.al };
  fn(next);
  syncState.set({ journal: next });
}

/** Da registro a lo que este equipo ya tenía antes de sincronizar (o se guardó sin diario). */
function seed() {
  const lib = library.get();
  const skew = syncState.get().skew;
  setJournal((j) => {
    for (const h of lib.history) {
      if (j.p[h.key]) continue;
      const r = progressRec(h, Math.round(h.updated + skew));
      if (r) j.p[r[0]] = r[1];
    }
    for (const [k, f] of Object.entries(lib.favorites)) {
      if (j.f[k]) continue;
      const r = favRec(k, f, 1);   // muy antiguo: si el otro equipo lo quitó, se quita también aquí
      if (r) j.f[k] = r;
    }
  });
}

// ---------- Unir ----------

/** Diario (fuentes con id local) → documento neutro. */
function neutral(j: Doc, srcOf: Map<string, string>): Doc {
  const out = empty();
  if (j.al) out.al = j.al;
  const put = <T extends { at: number }>(m: Record<string, T>, k: string, v: T) => {
    if (!m[k] || v.at > m[k].at) m[k] = v;
  };
  for (const [key, r] of Object.entries(j.p)) {
    if (key.startsWith("ext:")) { put(out.p, key, r); continue; }
    const src = r.sid && srcOf.get(r.sid);
    if (!src || !r.r || !r.k) continue;
    const { sid: _, ...rest } = r;
    put(out.p, r.k === "episode" ? `${src}|ep|${r.r}` : `${src}|${r.k}|${r.r}`, { ...rest, src });
  }
  for (const [key, f] of Object.entries(j.f)) {
    if (key.startsWith("ext:")) { put(out.f, key, f); continue; }
    const src = f.sid && srcOf.get(f.sid);
    if (!src || !f.r || !f.k) continue;
    const { sid: _, ...rest } = f;
    put(out.f, `${src}|${f.k}|${f.r}`, { ...rest, src });
  }
  return out;
}

const KEEP_GONE = 60 * 86400e3;

function prune(d: Doc, maxProgress = 300): Doc {
  const cut = now() - KEEP_GONE;
  const keep = (r: { at: number; gone?: true }) => !(r.gone && r.at < cut);
  const p = Object.entries(d.p).filter(([, r]) => keep(r)).sort((a, b) => b[1].at - a[1].at).slice(0, maxProgress);
  return clean<Doc>({ v: 1, p: Object.fromEntries(p), f: Object.fromEntries(Object.entries(d.f).filter(([, r]) => keep(r))), al: d.al });
}

function merge(mine: Doc, theirs: Doc): Doc {
  const pick = <T extends { at: number }>(a: Record<string, T>, b: Record<string, T>) => {
    const out = { ...b };
    for (const [k, v] of Object.entries(a)) if (!out[k] || v.at >= out[k].at) out[k] = v;
    return out;
  };
  return prune({ v: 1, p: pick(mine.p, theirs.p), f: pick(mine.f, theirs.f), al: newer(mine.al, theirs.al) });
}

/** JSON con las claves ordenadas, para saber si hay que subir algo. */
const canon = (v: unknown) =>
  JSON.stringify(v, (_, x) =>
    x && typeof x === "object" && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) : x,
  );

function parseDoc(data?: string): Doc {
  if (!data) return empty();
  let d: Partial<Doc> & { v?: number };
  try {
    d = JSON.parse(data);
  } catch {
    throw new Error("El documento de sincronización de Jellyfin está dañado.");
  }
  if (!d || typeof d !== "object") throw new Error("El documento de sincronización de Jellyfin está dañado.");
  if (d.v !== 1) throw new Error("Jellyfin tiene datos de otra versión de Just-Play: actualice la app en los dos equipos.");
  const ok = (r: unknown): r is { at: number } => !!r && typeof r === "object" && typeof (r as { at?: unknown }).at === "number";
  const only = <T>(m: unknown) => Object.fromEntries(Object.entries((m ?? {}) as Record<string, unknown>).filter(([, r]) => ok(r))) as Record<string, T>;
  const al = d.al && typeof d.al.t === "string" && typeof d.al.at === "number" ? { t: d.al.t, at: d.al.at } : undefined;
  return clean<Doc>({ v: 1, p: only<PRec>(d.p), f: only<FRec>(d.f), al });
}

// ---------- Aplicar lo que viene del otro equipo ----------

type Change<E> = { key: string; rec: PRec | FRec; entry?: E; gone: boolean };

/** Clave de este equipo para un registro neutro (o nada si aquí no está esa fuente). */
function localKey(nk: string, r: { src?: string; k?: string; r?: string }, local: Map<string, Synced>, fav: boolean) {
  if (nk.startsWith("ext:")) return nk;
  const s = r.src ? local.get(r.src) : undefined;
  if (!s || !r.r || !r.k) return null;
  if (fav) return `${s.id}:${r.k}:${r.r}`;
  return r.k === "episode" ? `${s.id}:ep:${r.r}` : r.k === "movie" ? `${s.id}:movie:${r.r}` : null;
}

async function localProgress(nk: string, r: PRec, local: Map<string, Synced>): Promise<Change<WatchEntry> | null> {
  const skew = syncState.get().skew;
  if (nk.startsWith("ext:")) {
    if (r.gone) return { key: nk, rec: r, gone: true };
    if (!r.u) return null;
    const extId = extIdOf(nk);
    const e = extStore.get().installed[extId];
    const anime: Anime | undefined = r.a && {
      ...r.a,
      adult: r.a.adult ?? (!!e && (categoryOf(e) === "hentai" || !!e.isNsfw)),
      label: r.a.label ?? r.s?.split(" · ")[0],
    };
    const play = clean<PlayRequest>({
      url: r.u, headers: r.h, title: r.t, subtitle: r.s, poster: r.p, key: nk, anime,
      from: r.sr ? { ext: clean<{ extId: string; link: string; name: string; imageUrl?: string }>({ extId, link: r.sr, name: r.st ?? r.t, imageUrl: r.sp ?? r.p }) } : undefined,
    });
    return { key: nk, rec: r, gone: false, entry: { key: nk, title: r.t, subtitle: r.s, poster: r.p, position: r.pos, duration: r.dur, updated: Math.round(r.at - skew), play } };
  }
  const s = r.src ? local.get(r.src) : undefined;
  if (!s || !r.r || (r.k !== "movie" && r.k !== "episode")) return null;
  const key = r.k === "episode" ? `${s.id}:ep:${r.r}` : `${s.id}:movie:${r.r}`;
  const { src: _, ...rest } = r;
  const rec: PRec = { ...rest, sid: s.id };
  if (r.gone) return { key, rec, gone: true };
  const img = (u?: string) => (s.kind === "jellyfin" ? jfRebase(s, u) : u);
  const url =
    s.kind === "jellyfin"
      ? await jfPlayUrl(s, r.r, r.ty)
      : `${root(s.server)}/${r.k === "episode" ? "series" : "movie"}/${s.user}/${s.pass}/${r.r}.${r.x || "mp4"}`;
  const item: Item | undefined =
    r.k === "episode"
      ? r.sr ? clean<Item>({ sourceId: s.id, kind: "series", id: r.sr, name: r.st ?? r.t, poster: img(r.sp ?? r.p), categoryId: r.cat }) : undefined
      : clean<Item>({ sourceId: s.id, kind: "movie", id: r.r, name: r.t, poster: img(r.p), categoryId: r.cat, ext: s.kind === "jellyfin" ? "m3u8" : r.x, url: s.kind === "jellyfin" ? url : undefined });
  const play = clean<PlayRequest>({ url, title: r.t, subtitle: r.s, poster: img(r.p), key, anime: r.a, from: item ? { item } : undefined });
  return { key, rec, gone: false, entry: { key, title: r.t, subtitle: r.s, poster: img(r.p), position: r.pos, duration: r.dur, updated: Math.round(r.at - skew), play } };
}

async function localFav(nk: string, f: FRec, local: Map<string, Synced>): Promise<Change<FavEntry> | null> {
  if (nk.startsWith("ext:")) {
    if (!f.e || !f.l) return null;
    if (f.gone) return { key: nk, rec: f, gone: true };
    const e = extStore.get().installed[f.e];
    const ref = extRef(f.e, f.l, f.t, f.p, f.n ?? (f.c === "hentai" || f.c === "jav" || !!e?.isNsfw));
    return { key: nk, rec: f, gone: false, entry: { title: ref.title, poster: ref.poster, ref: ref.ext, saved: ref } };
  }
  const s = f.src ? local.get(f.src) : undefined;
  if (!s || !f.r || !f.k) return null;
  const key = `${s.id}:${f.k}:${f.r}`;
  const { src: _, ...rest } = f;
  const rec: FRec = { ...rest, sid: s.id };
  if (f.gone) return { key, rec, gone: true };
  const poster = s.kind === "jellyfin" ? jfRebase(s, f.p) : f.p;
  const item = clean<Item>({
    sourceId: s.id, kind: f.k, id: f.r, name: f.t, poster, categoryId: f.cat,
    ext: s.kind === "jellyfin" ? "m3u8" : f.x,
    url: s.kind === "jellyfin" && f.k !== "series" ? await jfPlayUrl(s, f.r) : undefined,
  });
  const saved = { key, title: f.t, poster, type: "item" as const, nsfw: !!f.n, item };
  return { key, rec, gone: false, entry: { title: f.t, poster, ref: item, saved } };
}

let applying = false;

async function apply(doc: Doc, local: Map<string, Synced>) {
  const newer = (m: Record<string, { at: number }>, key: string, at: number) => !m[key] || m[key].at < at;
  // Primero lo que tarda (enlaces con la sesión de este equipo); luego todo de golpe.
  const ps: Change<WatchEntry>[] = [];
  const fs: Change<FavEntry>[] = [];
  for (const [nk, r] of Object.entries(doc.p)) {
    const key = localKey(nk, r, local, false);
    if (!key || !newer(syncState.get().journal.p, key, r.at)) continue;
    const c = await localProgress(nk, r, local).catch(() => null);
    if (c) ps.push(c);
  }
  for (const [nk, f] of Object.entries(doc.f)) {
    const key = localKey(nk, f, local, true);
    if (!key || !newer(syncState.get().journal.f, key, f.at)) continue;
    const c = await localFav(nk, f, local).catch(() => null);
    if (c) fs.push(c);
  }
  if (!ps.length && !fs.length) return;
  const j = syncState.get().journal;
  const lib = library.get();
  const hist = new Map(lib.history.map((h) => [h.key, h]));
  const favs = { ...lib.favorites };
  const jp = { ...j.p };
  const jf = { ...j.f };
  for (const c of ps) {
    if (!newer(jp, c.key, c.rec.at)) continue;   // cambió aquí mientras tanto
    if (c.gone) hist.delete(c.key);
    else if (c.entry) hist.set(c.key, c.entry);
    jp[c.key] = c.rec as PRec;
  }
  for (const c of fs) {
    if (!newer(jf, c.key, c.rec.at)) continue;
    if (c.gone) delete favs[c.key];
    else if (c.entry) favs[c.key] = c.entry;
    jf[c.key] = c.rec as FRec;
  }
  applying = true;
  try {
    library.set({ history: [...hist.values()].sort((a, b) => b.updated - a.updated).slice(0, 60), favorites: favs });
    syncState.set({ journal: prune({ v: 1, p: jp, f: jf, al: j.al }, 500) });
  } finally {
    applying = false;
    lastLib = library.get();
  }
}

// ---------- Cuándo ----------

let running = false;
let again = false;

/** Sube lo de este equipo y trae lo del otro. */
export async function syncNow(manual = false) {
  const st = syncState.get();
  if (!st.enabled && !manual) return;
  if (running) { again = true; return; }
  const home = syncHome();
  if (!home) return;
  running = true;
  syncBusy.set({ busy: true });
  try {
    // Cada fuente en su forma neutra (Jellyfin: el id del usuario; Xtream: el usuario).
    const srcOf = new Map<string, string>();
    const local = new Map<string, Synced>();
    for (const x of settings.get().sources) {
      let key: string | undefined;
      if (x.kind === "xtream" && x.user) key = `xt:${x.user}`;
      else if (x.kind === "jellyfin") key = await jfLogin(x).then((l) => `jf:${l.user}`, () => undefined);
      if (!key || (x.kind !== "xtream" && x.kind !== "jellyfin")) continue;
      srcOf.set(x.id, key);
      if (!local.has(key)) local.set(key, x);
    }
    const remote = await jfSyncLoad(home.jf);
    if (remote.date) {
      const skew = remote.date - Date.now();
      if (Math.abs(skew - syncState.get().skew) > 3000) syncState.set({ skew });
    }
    const theirs = parseDoc(remote.data);
    seed();
    // Lo apuntado con un reloj adelantado (antes de conocer la hora del servidor) no puede ganar a lo que venga después.
    const t = now();
    setJournal((j) => {
      for (const [k, r] of Object.entries(j.p)) if (r.at > t) j.p[k] = { ...r, at: t };
      for (const [k, r] of Object.entries(j.f)) if (r.at > t) j.f[k] = { ...r, at: t };
    });
    const merged = merge(neutral(syncState.get().journal, srcOf), theirs);
    if (canon(merged) !== canon(theirs)) await jfSyncSave(home.jf, JSON.stringify(merged));
    await apply(merged, local);
    // Sesión de AniList: la más nueva de los dos equipos es la que vale aquí.
    const mine = syncState.get().journal.al;
    const al = merged.al;
    if (al && (!mine || al.at >= mine.at)) {
      if (!mine || mine.at !== al.at || mine.t !== al.t) setJournal((j) => { j.al = al; });
      if (settings.get().anilistToken !== al.t && !isRejected(al.t)) {
        applyingToken = true;
        try { settings.set({ anilistToken: al.t }); } finally { applyingToken = false; }
      }
    }
    // Ningún equipo tiene sesión: se toma la del plugin Ani-Sync de Jellyfin, si la hay.
    if (!settings.get().anilistToken && !al?.t) {
      try {
        const r = await jfAniSyncToken(home.jf);
        if (r.token && !isRejected(r.token)) { settings.set({ anilistToken: r.token }); syncState.set({ alNote: "" }); }   // también la lleva al otro equipo
        else syncState.set({ alNote: AL_WHY[r.why ?? "none"] });
      } catch (e) {
        syncState.set({ alNote: `No se pudo leer la sesión de Jellyfin: ${errText(e)}` });
      }
    } else if (syncState.get().alNote) syncState.set({ alNote: "" });
    syncState.set({ last: Date.now(), error: "" });
  } catch (e) {
    jfForget(home.jf);
    syncState.set({ error: errText(e) });
  } finally {
    running = false;
    syncBusy.set({ busy: false });
    if (again) { again = false; schedule(1000); }
  }
}

let timer: ReturnType<typeof setTimeout> | undefined;
let due = 0;
let dueLong = false;

/** Sincroniza dentro de `ms`. Lo de «Continuar viendo» espera a que se deje de ver un rato (`long`). */
function schedule(ms: number, long = false) {
  const when = Date.now() + ms;
  if (timer) {
    if (!(long && dueLong) && due <= when) return;
    clearTimeout(timer);
  }
  due = when;
  dueLong = long;
  timer = setTimeout(() => { timer = undefined; void syncNow(); }, ms);
}

let lastLib = library.get();
let started = false;
let applyingToken = false;

/** Arranca la sincronización (una vez, al abrir la app). */
export function startSync() {
  if (started) return;
  started = true;
  syncBusy.set({ busy: false });
  lastLib = library.get();
  // Lo que cambia aquí entra en el diario.
  library.subscribe(() => {
    const cur = library.get();
    if (applying || cur === lastLib) { lastLib = cur; return; }
    const before = new Map(lastLib.history.map((h) => [h.key, h]));
    const oldFavs = lastLib.favorites;
    lastLib = cur;
    const t = now();
    let progress = false;
    let favs = false;
    setJournal((j) => {
      for (const h of cur.history) {
        if (before.get(h.key)?.updated === h.updated) continue;
        const r = progressRec(h, t);
        if (r) { j.p[r[0]] = r[1]; progress = true; }
      }
      for (const [k, f] of Object.entries(cur.favorites)) {
        if (oldFavs[k]) continue;
        const r = favRec(k, f, t);
        if (r) { j.f[k] = r; favs = true; }
      }
      for (const [k, f] of Object.entries(oldFavs)) {
        if (cur.favorites[k]) continue;
        const r = favRec(k, f, t);
        if (r) { j.f[k] = { ...r, gone: true }; favs = true; }
      }
    });
    if (favs) schedule(3000);
    else if (progress) schedule(60000, true);
  });
  // Iniciar o cerrar sesión en AniList aquí se lleva al otro equipo.
  let lastToken = settings.get().anilistToken;
  if (lastToken && !syncState.get().journal.al) setJournal((j) => { j.al = { t: lastToken, at: 1 }; });
  settings.subscribe(() => {
    const tok = settings.get().anilistToken;
    if (tok === lastToken) return;
    lastToken = tok;
    if (applyingToken || tokenFlags.silent) return;
    setJournal((j) => { j.al = { t: tok, at: now() }; });
    schedule(2000);
  });
  // Al cerrar el reproductor, en seguida.
  let playing = !!ui.get().player;
  ui.subscribe(() => {
    const p = !!ui.get().player;
    if (playing && !p) schedule(3000);
    playing = p;
  });
  // Al volver a la ventana y cada 5 minutos.
  window.addEventListener("focus", () => { if (Date.now() - syncState.get().last > 20000) void syncNow(); });
  setInterval(() => void syncNow(), 5 * 60000);
  void syncNow();
}
