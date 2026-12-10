import { useSyncExternalStore } from "react";
import { radio, type Song } from "./ytmusic";

/**
 * Reproductor de música dentro de la app. Usa el reproductor oficial de YouTube (IFrame API)
 * en un marco oculto, así que suena igual que en music.youtube.com sin sacar al navegador.
 */
export interface MusicState {
  queue: Song[];
  index: number;
  playing: boolean;
  loading: boolean;
  time: number;
  duration: number;
  volume: number;
  /** Emisión en directo (estaciones 24/7): sin barra de avance. */
  live?: boolean;
  error?: string;
}

let state: MusicState = { queue: [], index: -1, playing: false, loading: false, time: 0, duration: 0, volume: Number(localStorage.getItem("jw.music.vol") ?? 80) };
const subs = new Set<() => void>();
const set = (p: Partial<MusicState>) => { state = { ...state, ...p }; subs.forEach((f) => f()); };
export const useMusic = () => useSyncExternalStore((f) => (subs.add(f), () => subs.delete(f)), () => state);
export const current = () => state.queue[state.index];

// ---------------------------------------------------------------- IFrame API
/** En directo: lo dice YouTube, o el tiempo va muy por delante de la duración (las estaciones 24/7 dan horas raras). */
function isLive() {
  try {
    if (yt?.getVideoData?.()?.isLive) return true;
    const d = yt?.getDuration?.() ?? 0, t = yt?.getCurrentTime?.() ?? 0;
    return d > 0 && (t > d + 30 || d > 60 * 60 * 24);
  } catch { return false; }
}

declare global { interface Window { YT?: any; onYouTubeIframeAPIReady?: () => void } }
let yt: any = null;
let ready: Promise<any> | null = null;
let tick: number | undefined;

function api(): Promise<any> {
  if (ready) return ready;
  ready = new Promise((resolve) => {
    const host = document.createElement("div");
    host.id = "jw-yt-host";
    host.style.cssText = "position:fixed;width:1px;height:1px;left:-10px;bottom:0;opacity:0;pointer-events:none";
    const el = document.createElement("div");
    host.appendChild(el);
    document.body.appendChild(host);
    const make = () => {
      yt = new window.YT.Player(el, {
        width: 1,
        height: 1,
        host: "https://www.youtube.com",
        playerVars: { autoplay: 1, controls: 0, playsinline: 1, origin: location.origin },
        events: {
          onReady: () => { yt.setVolume(state.volume); resolve(yt); },
          onStateChange: (e: any) => {
            const S = window.YT.PlayerState;
            if (e.data === S.PLAYING) set({ playing: true, loading: false, duration: yt.getDuration() || state.duration, live: isLive(), error: undefined });
            else if (e.data === S.PAUSED) set({ playing: false });
            else if (e.data === S.BUFFERING) set({ loading: true });
            else if (e.data === S.ENDED) next(true);
          },
          onError: (e: any) => {
            // 101/150: el autor no deja reproducirlo fuera de YouTube. Se salta a la siguiente.
            const msg = e.data === 101 || e.data === 150 ? "Esta canción no se puede reproducir fuera de YouTube" : "No se pudo reproducir esta canción";
            set({ error: msg, loading: false });
            setTimeout(() => next(true), 1200);
          },
        },
      });
    };
    if (window.YT?.Player) make();
    else {
      window.onYouTubeIframeAPIReady = make;
      const s = document.createElement("script");
      s.src = "https://www.youtube.com/iframe_api";
      document.head.appendChild(s);
    }
  });
  clearInterval(tick);
  tick = window.setInterval(() => {
    if (yt?.getCurrentTime && state.playing) set({ time: yt.getCurrentTime(), duration: yt.getDuration() || state.duration, live: isLive() });
  }, 500);
  return ready;
}

async function load(index: number) {
  const s = state.queue[index];
  if (!s) return;
  set({ index, loading: true, time: 0, duration: 0, live: false, error: undefined });
  const p = await api();
  p.loadVideoById(s.videoId);
}

/** Reproduce una lista empezando por `start`. Con una sola canción, sigue con su radio. */
export async function playSongs(songs: Song[], start = 0) {
  if (!songs.length) return;
  set({ queue: songs, index: start });
  await load(start);
  if (songs.length === 1) {
    radio(songs[0].videoId).then((r) => {
      if (state.queue[0]?.videoId !== songs[0].videoId) return;
      set({ queue: [songs[0], ...r.filter((x) => x.videoId !== songs[0].videoId)] });
    }).catch(() => {});
  }
}

export function toggle() {
  if (!yt || state.index < 0) return;
  if (state.playing) yt.pauseVideo(); else yt.playVideo();
}
export function next(auto = false) {
  if (state.index + 1 < state.queue.length) load(state.index + 1);
  else if (auto) set({ playing: false });
}
export function prev() {
  if (state.time > 4 || state.index === 0) { yt?.seekTo(0, true); return; }
  load(state.index - 1);
}
export function seek(t: number) { yt?.seekTo(t, true); set({ time: t }); }
export function setVolume(v: number) {
  localStorage.setItem("jw.music.vol", String(v));
  yt?.setVolume(v);
  set({ volume: v });
}
export function jump(index: number) { load(index); }
export function stop() {
  yt?.stopVideo();
  set({ queue: [], index: -1, playing: false, loading: false, time: 0, duration: 0 });
}
