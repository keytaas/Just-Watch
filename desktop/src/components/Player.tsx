import Hls from "hls.js";
import { motion } from "framer-motion";
import { ArrowLeft, Download, ExternalLink } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { scrobble } from "../lib/anilist";
import { fileNameFor, openExternal, proxied, startDownload, startJustSet } from "../lib/native";
import { library, saveProgress, type PlayRequest } from "../lib/store";
import { errText, toast, ui } from "../lib/ui";

export function Player({ req }: { req: PlayRequest }) {
  const video = useRef<HTMLVideoElement>(null);
  const [state, setState] = useState<"loading" | "playing" | "error">("loading");
  const [error, setError] = useState("");
  const [chrome, setChrome] = useState(true);
  const scrobbled = useRef(false);

  const close = () => ui.set({ player: null });

  useEffect(() => {
    const v = video.current!;
    let hls: Hls | null = null;
    let cancelled = false;
    const resume = library.get().history.find((h) => h.key === req.key);
    const isHls = req.live || /\.m3u8(\?|$)/i.test(req.url);

    (async () => {
      const src = await proxied(req.url, req.headers);
      if (cancelled) return;
      const startHls = () => {
        hls?.destroy();
        hls = new Hls({ enableWorker: true, lowLatencyMode: !!req.live, maxBufferLength: 60 });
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
    v.addEventListener("playing", onPlaying);
    v.addEventListener("waiting", onWaiting);
    const timer = setInterval(() => {
      if (!v.duration || !isFinite(v.duration)) return;
      saveProgress(req, v.currentTime, v.duration);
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
      hls?.destroy();
      v.removeAttribute("src");
      v.load();
    };
  }, [req]);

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
      {state !== "playing" && (
        <div className="player-msg">
          {state === "loading" ? <div className="spinner" /> : <div style={{ maxWidth: 420 }}>{error}</div>}
        </div>
      )}
    </motion.div>
  );
}
