import { motion } from "framer-motion";
import { Check, ChevronLeft, ChevronRight, Copy, Play } from "lucide-react";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { settings } from "../lib/store";

export function Poster({ src, title, shape = "tall", progress, badge }: { src?: string; title: string; shape?: "tall" | "wide" | "square"; progress?: number; badge?: string }) {
  const [failed, setFailed] = useState(false);
  const [loaded, setLoaded] = useState(false);
  return (
    <div className={`poster ${shape === "tall" ? "" : shape}`}>
      {src && !failed ? (
        <img src={src} alt="" loading="lazy" referrerPolicy="no-referrer" style={{ opacity: loaded ? 1 : 0 }} onLoad={() => setLoaded(true)} onError={() => setFailed(true)} />
      ) : (
        <div className="fallback">{title}</div>
      )}
      {badge && <span className="badge">{badge}</span>}
      <div className="shine">
        <div className="play-bubble"><Play size={20} fill="currentColor" /></div>
      </div>
      {progress != null && progress > 0 && (
        <div className="progress-bar"><div style={{ width: `${Math.min(100, progress * 100)}%` }} /></div>
      )}
    </div>
  );
}

export function Card({ title, sub, src, onClick, shape, progress, badge, index = 0 }: { title: string; sub?: string; src?: string; onClick?: () => void; shape?: "tall" | "wide" | "square"; progress?: number; badge?: string; index?: number }) {
  return (
    <motion.div
      className="card"
      style={shape === "wide" ? { width: 280 } : undefined}
      initial={{ opacity: 0, y: 18 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ delay: Math.min(index, 14) * 0.03, type: "spring", stiffness: 260, damping: 26 }}
      whileHover={{ y: -6 }}
      whileTap={{ scale: 0.97 }}
      onClick={onClick}
    >
      <Poster src={src} title={title} shape={shape} progress={progress} badge={badge} />
      <div className="card-title">{title}</div>
      {sub && <div className="card-sub">{sub}</div>}
    </motion.div>
  );
}

export function PageWrap({ children }: { children: ReactNode }) {
  return (
    <motion.div className="page" initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -10 }} transition={{ duration: 0.28, ease: [0.2, 0.8, 0.2, 1] }}>
      {children}
    </motion.div>
  );
}

export function Tabs<T extends string>({ value, onChange, options, id }: { value: T; onChange: (v: T) => void; options: { id: T; label: string }[]; id: string }) {
  return (
    <div className="tabs">
      {options.map((o) => (
        <button key={o.id} className={`tab ${value === o.id ? "on" : ""}`} onClick={() => onChange(o.id)}>
          {value === o.id && <motion.div layoutId={`tab-${id}`} className="tab-bg" transition={{ type: "spring", stiffness: 400, damping: 34 }} />}
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Chips({ value, onChange, options, id }: { value: string; onChange: (v: string) => void; options: { id: string; label: string }[]; id: string }) {
  return (
    <div className="chips">
      {options.map((o) => (
        <button key={o.id} className={`chip ${value === o.id ? "on" : ""}`} onClick={() => onChange(o.id)}>
          {value === o.id && <motion.div layoutId={`chip-${id}`} className="chip-bg" transition={{ type: "spring", stiffness: 400, damping: 34 }} />}
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Switch({ on, onChange }: { on: boolean; onChange: (v: boolean) => void }) {
  return <button className={`switch ${on ? "on" : ""}`} onClick={() => onChange(!on)} aria-pressed={on} />;
}

export type ChibiMood = "wink" | "surprised" | "crossed" | "smile";

/** Qué cara de la mascota va con cada mensaje (el mismo criterio que en el iPhone). */
export function moodFor(title: string): ChibiMood {
  const t = title.toLowerCase();
  if (/no se pudo|error|falló/.test(t)) return "crossed";
  if (/sin resultados|nada por|no existe|borrada|no devolvió|no instalada/.test(t)) return "surprised";
  if (/conecte|busca|busque|bienvenid|qué busca/.test(t)) return "wink";
  return "smile";
}

/** Mascota chibi pequeña para estados vacíos y avisos. */
export function Chibi({ mood, size = 96 }: { mood: ChibiMood; size?: number }) {
  return <img className="chibi" src={`/chibi/${mood}.png`} alt="" style={{ height: size }} draggable={false} />;
}

export function Empty({ icon, title, children, mood }: { icon: string; title: string; children?: ReactNode; mood?: ChibiMood }) {
  return (
    <motion.div className="empty" initial={{ opacity: 0, scale: 0.96 }} animate={{ opacity: 1, scale: 1 }}>
      <Chibi mood={mood ?? moodFor(title)} />
      <b style={{ color: "var(--text)", fontSize: 18 }}>{title} <span className="kao">{icon}</span></b>
      {children}
    </motion.div>
  );
}

export function Spinner({ label }: { label?: string }) {
  return (
    <div className="empty">
      <div className="spinner" />
      {label}
    </div>
  );
}

/** Copia texto al portapapeles (con respaldo para WebView sin permiso de clipboard). */
export async function copyText(text: string) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    const t = document.createElement("textarea");
    t.value = text; t.style.position = "fixed"; t.style.opacity = "0";
    document.body.appendChild(t); t.select(); document.execCommand("copy"); t.remove();
  }
}

export function CopyButton({ text, size = 15, label }: { text: string; size?: number; label?: string }) {
  const [ok, setOk] = useState(false);
  return (
    <button className="icon-btn copy-btn" title="Copiar nombre" onClick={(e) => { e.stopPropagation(); copyText(text).then(() => { setOk(true); setTimeout(() => setOk(false), 1200); }); }}>
      {ok ? <Check size={size} /> : <Copy size={size} />}{label && <span style={{ marginLeft: 6 }}>{ok ? "Copiado" : label}</span>}
    </button>
  );
}

/**
 * Fila horizontal con flechas, al estilo Netflix: cada página empieza por el último título que se veía
 * (si se ven del 1 al 7, la siguiente va del 7 al 13).
 */
export function Shelf({ children, className = "hscroll", style }: { children: ReactNode; className?: string; style?: React.CSSProperties }) {
  const ref = useRef<HTMLDivElement>(null);
  const [edges, setEdges] = useState({ left: false, right: false });
  const measure = () => {
    const el = ref.current;
    if (!el) return;
    setEdges({ left: el.scrollLeft > 4, right: el.scrollLeft + el.clientWidth < el.scrollWidth - 4 });
  };
  useEffect(() => {
    measure();
    const el = ref.current;
    if (!el) return;
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, [Array.isArray(children) ? children.length : 1]);
  const page = (dir: 1 | -1) => {
    const el = ref.current;
    if (!el) return;
    const kids = Array.from(el.children) as HTMLElement[];
    const left = el.scrollLeft, right = left + el.clientWidth;
    let target: number;
    if (dir > 0) {
      // El último que se ve (aunque sea a medias) pasa a ser el primero.
      const last = kids.filter((k) => k.offsetLeft < right - 8).pop();
      target = last ? Math.min(last.offsetLeft - kids[0].offsetLeft, el.scrollWidth - el.clientWidth) : right;
      if (target <= left + 4) target = left + el.clientWidth * 0.8;
    } else {
      // Hacia atrás: el primero que se ve pasa a ser el último.
      const first = kids.find((k) => k.offsetLeft + k.offsetWidth > left + 8);
      target = first ? first.offsetLeft + first.offsetWidth - el.clientWidth - kids[0].offsetLeft : left - el.clientWidth;
      if (target >= left - 4) target = left - el.clientWidth * 0.8;
    }
    el.scrollTo({ left: Math.max(0, target), behavior: "smooth" });
  };
  return (
    <div className="shelf">
      {edges.left && <button className="shelf-arrow left" onClick={() => page(-1)} aria-label="Anteriores"><ChevronLeft size={26} /></button>}
      <div ref={ref} className={className} style={style} onScroll={measure}>{children}</div>
      {edges.right && <button className="shelf-arrow right" onClick={() => page(1)} aria-label="Siguientes"><ChevronRight size={26} /></button>}
    </div>
  );
}

/** Adónde van las descargas: al servidor (Importar → Jellyfin) o a este equipo («Descargados», sin internet). */
export function DestSwitch() {
  const s = settings.use();
  const small = typeof window !== "undefined" && window.matchMedia("(max-width: 760px)").matches;
  return (
    <div className="dest-switch" title="Adónde van las descargas">
      <span>Descargar en</span>
      <Tabs id="dest" value={s.downloadDest ?? "server"} onChange={(v) => settings.set({ downloadDest: v })}
        options={[{ id: "server", label: "Servidor" }, { id: "device", label: small ? "Este móvil" : "Este equipo" }]} />
    </div>
  );
}
