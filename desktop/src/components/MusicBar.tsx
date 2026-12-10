import { AnimatePresence, motion } from "framer-motion";
import { ExternalLink, ListMusic, Pause, Play, SkipBack, SkipForward, Volume2, X } from "lucide-react";
import { useState } from "react";
import { jump, next, prev, seek, setVolume, stop, toggle, useMusic } from "../lib/musicplayer";
import { ytmPlay } from "../lib/ytmusic";
import { CopyButton } from "./common";
import { DownloadButton, LikeButton } from "./MusicButtons";

const mmss = (s: number) => (isFinite(s) && s > 0 ? `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}` : "0:00");

/** Barra de reproducción de música, abajo, en todas las páginas. */
export function MusicBar() {
  const m = useMusic();
  const [showQueue, setShowQueue] = useState(false);
  const s = m.queue[m.index];
  return (
    <AnimatePresence>
      {s && (
        <motion.div className="music-bar" initial={{ y: 90, opacity: 0 }} animate={{ y: 0, opacity: 1 }} exit={{ y: 90, opacity: 0 }} transition={{ type: "spring", stiffness: 320, damping: 30 }}>
          <img loading="lazy" decoding="async" src={s.thumb || `https://i.ytimg.com/vi/${s.videoId}/hqdefault.jpg`} alt="" referrerPolicy="no-referrer" className={m.playing ? "spin-soft" : ""} />
          <div className="mb-info">
            <b>{s.title}</b>
            <small>{m.error ?? s.artist}</small>
          </div>
          <div className="mb-actions">
            {!s.src && <LikeButton id={s.videoId} />}
            {!s.src && <DownloadButton id={s.videoId} />}
            <CopyButton text={s.artist ? `${s.title} - ${s.artist}` : s.title} size={14} />
          </div>
          <div className="mb-center">
            <div className="mb-buttons">
              <button className="icon-btn" onClick={prev} title="Anterior"><SkipBack size={16} /></button>
              <motion.button className="icon-btn mb-play" whileTap={{ scale: 0.85 }} onClick={toggle} title={m.playing ? "Pausa" : "Reproducir"}>
                {m.loading ? <div className="spinner" style={{ width: 16, height: 16, borderWidth: 2, margin: 0 }} /> : m.playing ? <Pause size={18} /> : <Play size={18} />}
              </motion.button>
              <button className="icon-btn" onClick={() => next()} title="Siguiente"><SkipForward size={16} /></button>
            </div>
            {m.live ? (
              <div className="mb-seek mb-live"><span className="live-dot" /> EN VIVO</div>
            ) : (
              <div className="mb-seek">
                <small>{mmss(m.time)}</small>
                <input type="range" min={0} max={Math.max(m.duration, 1)} step={1} value={Math.min(m.time, m.duration || 0)} onChange={(e) => seek(Number(e.target.value))} />
                <small>{mmss(m.duration)}</small>
              </div>
            )}
          </div>
          <div className="mb-right">
            <Volume2 size={15} className="muted" />
            <input type="range" min={0} max={100} value={m.volume} onChange={(e) => setVolume(Number(e.target.value))} style={{ width: 80 }} />
            <button className="icon-btn" onClick={() => setShowQueue(!showQueue)} title="Cola"><ListMusic size={16} /></button>
            {!s.src && <button className="icon-btn" onClick={() => { if (m.playing) toggle(); ytmPlay(s.videoId); }} title="Abrir en la ventana de YouTube Music"><ExternalLink size={15} /></button>}
            <button className="icon-btn" onClick={stop} title="Cerrar"><X size={16} /></button>
          </div>
          <AnimatePresence>
            {showQueue && (
              <motion.div className="mb-queue panel" initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 12 }}>
                <h3>A continuación</h3>
                {m.queue.map((q, i) => (
                  <div key={q.videoId + i} className={`song ${i === m.index ? "active" : ""}`} onClick={() => jump(i)}>
                    <img loading="lazy" decoding="async" src={q.thumb || `https://i.ytimg.com/vi/${q.videoId}/mqdefault.jpg`} alt="" referrerPolicy="no-referrer" />
                    <div style={{ minWidth: 0 }}><b>{q.title}</b><small>{q.artist}</small></div>
                  </div>
                ))}
              </motion.div>
            )}
          </AnimatePresence>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
