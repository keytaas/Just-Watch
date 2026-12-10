import { fetch } from "@tauri-apps/plugin-http";
import { isPermissionGranted, requestPermission, sendNotification } from "@tauri-apps/plugin-notification";
import { ext, extStore, isAnime } from "../mangayomi/runtime";
import { airingState } from "./airing";
import { gql } from "./anilist";
import { createStore, library, settings } from "./store";

/*
 * Avisos de capítulos nuevos de manga.
 *  - Lo que lee en AniList («Leyendo» o «Releyendo»): último capítulo según MangaUpdates y MangaDex,
 *    buscando con todos sus nombres (romaji, inglés, nativo y sinónimos).
 *  - Lo guardado en «Mi lista» desde fuentes de manga (JustGet o instaladas): número de capítulos de la ficha.
 * Sin duplicados: cada obra avisa una vez por capítulo, aunque la encuentren varias fuentes.
 * La primera vez que ve una obra solo apunta por dónde va (no avisa de golpe de todo lo atrasado).
 */

const norm = (s: string) => s.toLowerCase().normalize("NFKD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9぀-ヿ一-鿿]+/g, "");
const chapterNum = (s: string) => {
  const m = s.match(/(?:cap(?:[ií]tulo)?|ch(?:apter)?|#)\s*\.?\s*(\d+(?:\.\d+)?)/i) ?? s.match(/(\d+(?:\.\d+)?)(?!.*\d)/);
  return m ? parseFloat(m[1]) : 0;
};

/** Por dónde va cada obra: "al:<id>" o "ext:<id>:<enlace>" → último capítulo ya visto o avisado. */
export const mangaAlerts = createStore<{ seen: Record<string, number>; last: number }>("jw.mangaalerts", { seen: {}, last: 0 });

interface Reading { id: number; progress: number; names: string[]; title: string; adult: boolean }

async function reading(): Promise<Reading[]> {
  const me = await gql<{ Viewer: { id: number } }>("query { Viewer { id } }");
  const d = await gql<{ MediaListCollection: { lists: { entries: { progress: number; media: { id: number; isAdult: boolean; synonyms: string[]; title: { romaji: string; english?: string; native?: string } } }[] }[] } }>(
    `query($u:Int){ MediaListCollection(userId:$u, type:MANGA, status_in:[CURRENT, REPEATING]){ lists { entries { progress media { id isAdult synonyms title { romaji english native } } } } } }`,
    { u: me.Viewer.id },
  );
  return d.MediaListCollection.lists.flatMap((l) => l.entries).map((e) => {
    const t = e.media.title;
    const names = [t.english, t.romaji, t.native, ...(e.media.synonyms ?? [])].filter((x): x is string => !!x);
    return { id: e.media.id, progress: e.progress, names, title: t.english || t.romaji, adult: e.media.isAdult };
  });
}

/** Último capítulo en MangaUpdates (cualquier idioma), si encuentra la obra con alguno de sus nombres. */
async function fromMangaUpdates(names: string[]): Promise<number> {
  const want = new Set(names.map(norm));
  for (const n of names.slice(0, 3)) {
    const r = await fetch("https://api.mangaupdates.com/v1/series/search", {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ search: n, perpage: 5 }),
    });
    if (!r.ok) continue;
    const j = (await r.json()) as { results?: { hit_title?: string; record?: { series_id: number; title?: string; latest_chapter?: number } }[] };
    const hit = j.results?.find((x) => want.has(norm(x.hit_title ?? "")) || want.has(norm(x.record?.title ?? "")));
    if (!hit?.record) continue;
    if (hit.record.latest_chapter) return hit.record.latest_chapter;
    const s = await fetch(`https://api.mangaupdates.com/v1/series/${hit.record.series_id}`);
    if (s.ok) return ((await s.json()) as { latest_chapter?: number }).latest_chapter ?? 0;
  }
  return 0;
}

/** Último capítulo en MangaDex en español o inglés. */
async function fromMangaDex(names: string[]): Promise<number> {
  const want = new Set(names.map(norm));
  for (const n of names.slice(0, 2)) {
    const r = await fetch(`https://api.mangadex.org/manga?limit=5&title=${encodeURIComponent(n)}&contentRating[]=safe&contentRating[]=suggestive&contentRating[]=erotica&contentRating[]=pornographic`);
    if (!r.ok) continue;
    const j = (await r.json()) as { data?: { id: string; attributes: { title: Record<string, string>; altTitles: Record<string, string>[] } }[] };
    const m = j.data?.find((x) => [...Object.values(x.attributes.title), ...x.attributes.altTitles.flatMap((a) => Object.values(a))].some((t) => want.has(norm(t))));
    if (!m) continue;
    const f = await fetch(`https://api.mangadex.org/manga/${m.id}/feed?limit=1&order[chapter]=desc&translatedLanguage[]=es&translatedLanguage[]=es-la&translatedLanguage[]=en&contentRating[]=safe&contentRating[]=suggestive&contentRating[]=erotica&contentRating[]=pornographic`);
    if (!f.ok) return 0;
    const c = (await f.json()) as { data?: { attributes: { chapter?: string } }[] };
    return parseFloat(c.data?.[0]?.attributes.chapter ?? "0") || 0;
  }
  return 0;
}

async function notify(lines: string[]) {
  if (!lines.length) return;
  let ok = await isPermissionGranted();
  if (!ok) ok = (await requestPermission()) === "granted";
  if (!ok) return;
  for (const l of lines.slice(0, 5)) sendNotification({ title: "Nuevo capítulo", body: l });
  if (lines.length > 5) sendNotification({ title: "Nuevos capítulos", body: `Y ${lines.length - 5} más` });
}

let running = false;

export async function checkManga() {
  if (running || !airingState.get().alerts) return;
  running = true;
  const seen = { ...mangaAlerts.get().seen };
  const lines: string[] = [];
  /** Obras ya avisadas en esta vuelta (por nombre y capítulo) para no repetir entre AniList y las fuentes. */
  const told = new Map<string, number>();
  const showH = settings.get().showH;
  try {
    // 1) AniList
    if (settings.get().anilistToken) {
      for (const m of await reading().catch(() => [] as Reading[])) {
        if (m.adult && !showH) continue;
        const latest = Math.max(await fromMangaUpdates(m.names).catch(() => 0), await fromMangaDex(m.names).catch(() => 0));
        if (!latest) continue;
        const key = `al:${m.id}`;
        const before = seen[key];
        seen[key] = Math.max(before ?? 0, latest);
        if (before !== undefined && latest > before && latest > m.progress) {
          lines.push(`${m.title} · capítulo ${latest}`);
          for (const n of m.names) told.set(norm(n), latest);
        }
      }
    }
    // 2) «Mi lista» de fuentes de manga
    const installed = extStore.get().installed;
    for (const [k, f] of Object.entries(library.get().favorites)) {
      const r = f.saved;
      if (!r || r.type !== "ext" || !r.ext) continue;
      const e = installed[r.ext.extId];
      if (!e || isAnime(e) || (r.nsfw && !showH)) continue;
      const d = await ext.detail(r.ext.extId, r.ext.link).catch(() => null);
      const chs = d?.chapters ?? [];
      if (!chs.length) continue;
      const latest = Math.max(...chs.map((c) => chapterNum(c.name)), chs.length);
      const key = `ext:${k}`;
      const before = seen[key];
      seen[key] = Math.max(before ?? 0, latest);
      if (before === undefined || latest <= before) continue;
      if ((told.get(norm(r.title)) ?? -1) >= latest) continue;   // ya avisado por AniList
      told.set(norm(r.title), latest);
      lines.push(`${r.title} · ${chs[0]?.name ?? `capítulo ${latest}`} (${e.name})`);
    }
    mangaAlerts.set({ seen, last: Date.now() });
    await notify(lines);
  } finally {
    running = false;
  }
}

let started = false;
/** Cada 3 horas mientras la app está abierta (y al abrirla). */
export function startMangaAlerts() {
  if (started) return;
  started = true;
  setTimeout(() => void checkManga(), 60000);
  setInterval(() => void checkManga(), 3 * 3600e3);
}
