import Hls from "hls.js";
import { dataSaverOn } from "../lib/datasaver";
import { motion } from "framer-motion";
import { ArrowLeft, Download, ExternalLink, FastForward, Play, SkipForward } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { scrobble } from "../lib/anilist";
import { noteProgress } from "../lib/watched";
import { fileNameFor, openExternal, proxied, startDownload, startJustSet } from "../lib/native";
import { library, saveProgress, type PlayRequest } from "../lib/store";
import { nextFor, skipTimes, type SkipInterval } from "../lib/nextup";
import { errText, play, toast, ui } from "../lib/ui";

export function Player({ req }: { req: PlayRequest }) {
  const video = useRef<HTMLVideoElement>(null);
  const [state, setState] = useState<"loading" | "playing" | "error">("loading");
  const [error, setError] = useState("");
  const [chrome, setChrome] = useState(true);
  const scrobbled = useRef(false);
  const [t, setT] = useState(0);
  const [dur, setDur] = useState(0);
  const [skips, setSkips] = useState<SkipInterval[]>([]);
  /** Segundos que faltan para el siguiente episodio (al acabar este). */
  const [countdown, setCountdown] = useState<number | null>(null);
  const [loadingNext, setLoadingNext] = useState(false);
  const next = nextFor(req.key);

  const goNext = async () => {
    const n = nextFor(req.key);
    if (!n || loadingNext) return;
    setCountdown(null);
    setLoadingNext(true);
    try {
      const r = await n.load();
      if (r) play(r);   // el reproductor se queda abierto y carga el nuevo
      else toast("No se encontró el siguiente episodio.", "err");
    } catch (e) {
      toast(errText(e), "err");
    } finally {
      setLoadingNext(false);
    }
  };
  const goNextRef = useRef(goNext);
  goNextRef.current = goNext;

  const close = () => ui.set({ player: null });

  useEffect(() => {
    const v = video.current!;
    let hls: Hls | null = null;
    let cancelled = false;
    const resume = library.get().history.find((h) => h.key === req.key);
    const isHls = req.live || /\.m3u8(\?|$)/i.test(req.url);
    scrobbled.current = false;
    setT(0);
    setDur(0);
    setSkips([]);
    setCountdown(null);
    if (req.anime) skipTimes(req.anime.series, req.anime.episode).then((s) => !cancelled && setSkips(s));

    (async () => {
      const src = await proxied(req.url, req.headers);
      if (cancelled) return;
      const startHls = () => {
        hls?.destroy();
        hls = new Hls({ enableWorker: true, lowLatencyMode: !!req.live, maxBufferLength: 60 });
        // Ahorro de datos: como mucho ~480p.
        if (dataSaverOn()) hls.on(Hls.Events.MANIFEST_PARSED, (_e, d) => {
          const ok = d.levels.map((l, i) => [l.height || 0, i] as const).filter(([h]) => h && h <= 480);
          if (ok.length && hls) hls.autoLevelCapping = ok.sort((a, b) => b[0] - a[0])[0][1];
        });
        hls.loadSource(src);
        hls.attachMedia(v);
        hls.on(Hls.Events.ERROR, (_, d) => {
          if (d.fatal) {
            setState("error");
            setError(`No se pudo reproducir (${d.details}).`);
          }
        });
      };
      if (isHls && Hls.isSupported()) startHls();
      else {
        v.src = src;
        v.onerror = () => {
          // Algunos servidores mandan HLS sin extensión: probamos con hls.js.
          if (!hls && Hls.isSupported()) startHls();
          else {
            setState("error");
            setError("Este formato no se puede reproducir aquí. Pruebe con el reproductor externo.");
          }
        };
      }
      v.addEventListener("loadedmetadata", () => {
        if (resume && resume.position > 10 && resume.position < resume.duration - 30) v.currentTime = resume.position;
        v.play().catch(() => {});
      }, { once: true });
    })();

    const onPlaying = () => setState("playing");
    const onWaiting = () => setState((s) => (s === "error" ? s : "loading"));
    const onTime = () => {
      setT(v.currentTime);
      if (isFinite(v.duration)) setDur(v.duration);
    };
    const onEnded = () => nextFor(req.key) && setCountdown(5);
    v.addEventListener("playing", onPlaying);
    v.addEventListener("waiting", onWaiting);
    v.addEventListener("timeupdate", onTime);
    v.addEventListener("ended", onEnded);
    const timer = setInterval(() => {
      if (!v.duration || !isFinite(v.duration)) return;
      saveProgress(req, v.currentTime, v.duration);
      noteProgress(req.key, v.currentTime, v.duration);
      if (req.anime && !scrobbled.current && v.currentTime / v.duration > 0.85) {
        scrobbled.current = true;
        scrobble(req.anime.series, req.anime.episode)
          .then((m) => m && toast(m, "ok"))
          .catch((e) => toast(`AniList: ${errText(e)}`, "err"));
      }
    }, 5000);
    return () => {
      cancelled = true;
      clearInterval(timer);
      if (v.duration && isFinite(v.duration)) saveProgress(req, v.currentTime, v.duration);
      v.removeEventListener("playing", onPlaying);
      v.removeEventListener("waiting", onWaiting);
      v.removeEventListener("timeupdate", onTime);
      v.removeEventListener("ended", onEnded);
      hls?.destroy();
      v.removeAttribute("src");
      v.load();
    };
  }, [req]);

  // Cuenta atrás hasta el siguiente episodio.
  useEffect(() => {
    if (countdown === null) return;
    if (countdown <= 0) {
      goNextRef.current();
      return;
    }
    const id = setTimeout(() => setCountdown((c) => (c === null ? null : c - 1)), 1000);
    return () => clearTimeout(id);
  }, [countdown]);

  useEffect(() => {
    let t: ReturnType<typeof setTimeout>;
    const show = () => {
      setChrome(true);
      clearTimeout(t);
      t = setTimeout(() => setChrome(false), 2800);
    };
    const key = (e: KeyboardEvent) => {
      const v = video.current!;
      if (e.key === "Escape") close();
      else if (e.key === " ") { e.preventDefault(); v.paused ? v.play() : v.pause(); }
      else if (e.key === "ArrowRight") v.currentTime += 10;
      else if (e.key === "ArrowLeft") v.currentTime -= 10;
      else if (e.key.toLowerCase() === "f") document.fullscreenElement ? document.exitFullscreen() : v.requestFullscreen();
      else if (e.key.toLowerCase() === "n") goNextRef.current();
      show();
    };
    show();
    window.addEventListener("mousemove", show);
    window.addEventListener("keydown", key);
    return () => {
      clearTimeout(t);
      window.removeEventListener("mousemove", show);
      window.removeEventListener("keydown", key);
    };
  }, []);

  const download = async () => {
    try {
      if (req.anime) {
        await startJustSet({ url: req.url, kind: { anime: { series: req.anime.series, adult: !!req.anime.adult } }, episode: req.anime.label ?? `Episodio ${req.anime.episode}`, poster: req.poster, headers: req.headers, meta: { name: req.anime.series, imageUrl: req.poster } });
      } else {
        await startDownload({ url: req.url, title: req.title, fileName: fileNameFor(req.subtitle ? `${req.title} - ${req.subtitle}` : req.title, req.url), poster: req.poster, headers: req.headers });
      }
      toast("Añadido a descargas", "ok");
    } catch (e) {
      toast(errText(e), "err");
    }
  };

  const op = skips.find((x) => x.kind === "op" && t >= x.start && t < x.end - 1);
  const ed = skips.find((x) => x.kind === "ed" && t >= x.start && t < x.end - 1);
  /** Últimos 30 s cuando AniSkip no sabe dónde empieza el ending. */
  const nearEnd = dur > 120 && t > dur - 30 && !skips.some((x) => x.kind === "ed");
  const seek = (s: number) => { if (video.current) video.current.currentTime = s; };

  return (
    <motion.div className="player" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
      <video ref={video} controls autoPlay playsInline />
      <div className={`player-top ${chrome ? "" : "hidden"}`}>
        <button className="icon-btn" onClick={close} title="Volver (Esc)"><ArrowLeft size={18} /></button>
        <div className="t">
          <b>{req.title}</b>
          {req.subtitle && <small>{req.subtitle}</small>}
        </div>
        {!req.live && !req.url.includes(".m3u8") && (
          <button className="btn small" onClick={download}><Download size={15} /> Descargar</button>
        )}
        <button className="btn small" onClick={() => openExternal(req.url)} title="Abrir en VLC u otro reproductor">
          <ExternalLink size={15} /> Externo
        </button>
      </div>
      {countdown !== null && next ? (
        <div className="skip-card">
          <span>Siguiente: <b>{next.label}</b> en {countdown} s</span>
          <div className="row" style={{ gap: 8 }}>
            <button className="btn small" onClick={() => setCountdown(null)}>Cancelar</button>
            <button className="btn small primary" onClick={goNext}><Play size={14} /> Ver ahora</button>
          </div>
        </div>
      ) : op ? (
        <button className="skip-btn" onClick={() => seek(op.end)}><FastForward size={16} /> Saltar opening</button>
      ) : next && (ed || nearEnd) ? (
        <button className="skip-btn" onClick={goNext} title="Siguiente episodio (N)"><SkipForward size={16} /> Siguiente: {next.label}</button>
      ) : ed ? (
        <button className="skip-btn" onClick={() => seek(ed.end)}><FastForward size={16} /> Saltar ending</button>
      ) : null}
      {(state !== "playing" || loadingNext) && (
        <div className="player-msg">
          {state === "loading" || loadingNext ? <div className="spinner" /> : <div style={{ maxWidth: 420 }}>{error}</div>}
        </div>
      )}
    </motion.div>
  );
}
