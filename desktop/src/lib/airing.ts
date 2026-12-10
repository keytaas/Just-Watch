import { isPermissionGranted, requestPermission, sendNotification } from "@tauri-apps/plugin-notification";
import { gql } from "./anilist";
import { createStore, settings } from "./store";

/** Un episodio que se estrena, según el calendario de AniList. */
export interface Airing {
  episode: number;
  airingAt: number;
  media: {
    id: number;
    title: { romaji: string; english?: string };
    coverImage: { large: string };
    isAdult: boolean;
    format?: string;
    mediaListEntry?: { status: string } | null;
  };
}

/** Estrenos entre dos momentos (en segundos), en orden. Con sesión, cada uno trae si está en su lista. */
export async function airingBetween(from: number, to: number): Promise<Airing[]> {
  const out: Airing[] = [];
  for (let page = 1; page <= 6; page++) {
    const d = await gql<{ Page: { pageInfo: { hasNextPage: boolean }; airingSchedules: Airing[] } }>(
      `query($a:Int,$b:Int,$p:Int){ Page(page:$p, perPage:50){ pageInfo { hasNextPage } airingSchedules(airingAt_greater:$a, airingAt_lesser:$b, sort:TIME){ episode airingAt media { id title { romaji english } coverImage { large } isAdult format mediaListEntry { status } } } } }`,
      { a: from, b: to, p: page },
    );
    out.push(...d.Page.airingSchedules);
    if (!d.Page.pageInfo.hasNextPage) break;
  }
  return out;
}

/** Solo avisa de lo que tiene como «Viendo» o «Volviendo a ver». */
const FOLLOW = ["CURRENT", "REPEATING"];
export const follows = (a: Airing) => !!a.media.mediaListEntry && FOLLOW.includes(a.media.mediaListEntry.status);
export const airingTitle = (a: Airing) => a.media.title.english || a.media.title.romaji;

/** Ajustes y última revisión de los avisos de episodios nuevos. */
export const airingState = createStore<{ alerts: boolean; last: number }>("jw.airing", { alerts: true, last: 0 });

let started = false;

/** Cada 15 minutos mira qué episodios de lo que sigue en AniList se han estrenado y lo avisa. */
export function startAiringAlerts() {
  if (started) return;
  started = true;
  const tick = async () => {
    const st = airingState.get();
    const now = Math.floor(Date.now() / 1000);
    if (!st.alerts || !settings.get().anilistToken) { airingState.set({ last: now }); return; }
    // La primera vez (o tras mucho tiempo) solo mira las últimas 12 horas, para no avisar de golpe de todo.
    const from = Math.max(st.last || now - 3600, now - 12 * 3600);
    try {
      const list = (await airingBetween(from, now + 1)).filter(follows).filter((a) => !a.media.isAdult || settings.get().showH);
      airingState.set({ last: now });
      if (!list.length) return;
      let ok = await isPermissionGranted();
      if (!ok) ok = (await requestPermission()) === "granted";
      if (!ok) return;
      for (const a of list.slice(0, 5)) sendNotification({ title: "Nuevo episodio", body: `${airingTitle(a)} · episodio ${a.episode}` });
      if (list.length > 5) sendNotification({ title: "Nuevos episodios", body: `Y ${list.length - 5} más de su lista de AniList` });
    } catch {
      /* sin red: se vuelve a intentar en la próxima vuelta */
    }
  };
  void tick();
  setInterval(() => void tick(), 15 * 60000);
}
