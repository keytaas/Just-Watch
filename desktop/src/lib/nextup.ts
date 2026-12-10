import { fetch } from "@tauri-apps/plugin-http";
import { malIdFor } from "./anilist";
import type { PlayRequest } from "./store";

/** El episodio siguiente: la ficha lo deja apuntado al reproducir y el reproductor lo pide al acabar. */
export interface NextUp { label: string; load: () => Promise<PlayRequest | null> }

const nexts = new Map<string, NextUp>();
export const setNext = (key: string, n?: NextUp) => (n ? nexts.set(key, n) : nexts.delete(key));
export const nextFor = (key: string) => nexts.get(key);

/** Opening o ending de un episodio, según AniSkip (api.aniskip.com), en segundos. */
export interface SkipInterval { kind: "op" | "ed"; start: number; end: number }

const skipCache = new Map<string, SkipInterval[]>();

/** Sin red, sin datos o si la serie no está en AniList devuelve []: el reproductor sigue igual. */
export async function skipTimes(series: string, episode: number): Promise<SkipInterval[]> {
  const key = `${series}#${episode}`;
  const hit = skipCache.get(key);
  if (hit) return hit;
  try {
    const mal = episode > 0 ? await malIdFor(series) : null;
    if (!mal) return [];
    const r = await fetch(`https://api.aniskip.com/v2/skip-times/${mal}/${episode}?types[]=op&types[]=ed&episodeLength=0`);
    const j = (await r.json()) as { results?: { interval: { startTime: number; endTime: number }; skipType: string }[] };
    const list = (j.results ?? [])
      .filter((x) => (x.skipType === "op" || x.skipType === "ed") && x.interval.endTime > x.interval.startTime)
      .map((x) => ({ kind: x.skipType as "op" | "ed", start: x.interval.startTime, end: x.interval.endTime }));
    skipCache.set(key, list);
    return list;
  } catch {
    return [];
  }
}

/** El capítulo con el número siguiente; si los nombres no traen número, el de al lado
 *  (las listas de Mangayomi suelen ir del más nuevo al más viejo). */
export function nextChapter<T extends { name: string }>(list: T[], current: T, numberIn: (n: string) => number): T | undefined {
  const n = numberIn(current.name);
  if (n > 0) return list.find((c) => numberIn(c.name) === n + 1);
  const i = list.indexOf(current);
  return i > 0 ? list[i - 1] : undefined;
}
