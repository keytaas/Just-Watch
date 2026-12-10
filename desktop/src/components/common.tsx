import { motion } from "framer-motion";
import { Check, Copy, Play } from "lucide-react";
import { useState, type ReactNode } from "react";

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

export function Empty({ icon, title, children }: { icon: string; title: string; children?: ReactNode }) {
  return (
    <motion.div className="empty" initial={{ opacity: 0, scale: 0.96 }} animate={{ opacity: 1, scale: 1 }}>
      <div className="big">{icon}</div>
      <b style={{ color: "var(--text)", fontSize: 18 }}>{title}</b>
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
