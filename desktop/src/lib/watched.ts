import { useEffect, useState } from "react";
import { anilistProgress } from "./anilist";
import { createStore, settings } from "./store";

/**
 * Episodios vistos. Aparte del historial de «Continuar viendo» (que solo guarda los últimos 60),
 * así las marcas no desaparecen al ver cosas nuevas. Se marca al pasar del 85 %.
 */
export const watched = createStore<{ keys: Record<string, number> }>("jw.watched", { keys: {} });

export function markWatched(key: string, on = true) {
  watched.set((s) => {
    const keys = { ...s.keys };
    if (on) keys[key] = Date.now(); else delete keys[key];
    return { keys };
  });
}

export function noteProgress(key: string, position: number, duration: number) {
  if (duration > 30 && position / duration > 0.85 && !watched.get().keys[key]) markWatched(key);
}

/** Progreso de AniList de una serie (para marcar lo que vio en otro sitio). 0 si no hay sesión o no la encuentra. */
export function useAniListProgress(title: string | undefined, type: "ANIME" | "MANGA" = "ANIME") {
  const token = settings.use().anilistToken;
  const [p, setP] = useState(0);
  useEffect(() => {
    if (!token || !title) return;
    let off = false;
    anilistProgress(title, type).then((n) => { if (!off) setP(n); }).catch(() => {});
    return () => { off = true; };
  }, [title, token, type]);
  return p;
}
