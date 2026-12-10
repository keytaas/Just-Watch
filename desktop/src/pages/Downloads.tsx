import { AnimatePresence, motion } from "framer-motion";
import { BookOpen, Check, FolderOpen, Play, RefreshCw, Trash2, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { openPath } from "@tauri-apps/plugin-opener";
import { DestSwitch, Empty, PageWrap, Spinner, Switch, Tabs } from "../components/common";
import { fileUrl, markSeen, offline, offlinePages, removeOffline, removeSeen, seenBytes, type OffItem, type OffSeries } from "../lib/offline";
import { cancelDownload, downloads, fmtBytes, jellyfinScan, type Stage } from "../lib/native";
import { settings } from "../lib/store";
import { errText, go, play, toast, ui } from "../lib/ui";

const LABEL: Record<Stage, string> = {
  queued: "En cola",
  downloading: "Descargando",
  extracting: "Descomprimiendo en la biblioteca",
  moving: "Moviendo a la biblioteca",
  scanning: "Avisando a Jellyfin",
  done: "Listo",
  error: "Error",
  cancelled: "Cancelada",
};

export function DownloadsPage() {
  const { items } = downloads.use();
  const s = settings.use();
  const active = items.filter((d) => !["done", "error", "cancelled"].includes(d.stage));
  const off = offline.use().series;
  const [tab, setTab] = useState<"queue" | "offline">("queue");

  return (
    <PageWrap>
      <div className="eyebrow">● Carpeta de importación → Jellyfin</div>
      <h1 className="page-title">Descargas</h1>
      <p className="page-sub">
        {s.importDir ? <>Se guardan en <b>{s.importDir}</b>{s.libraryDir && <> y terminan en <b>{s.libraryDir}</b></>}.</> : "Aún no ha elegido la carpeta de importación."}
      </p>
      <div className="toolbar">
        <Tabs id="dl-tab" value={tab} onChange={setTab} options={[{ id: "queue", label: "Cola" }, { id: "offline", label: `Descargados${off.length ? ` (${off.length})` : ""}` }]} />
        <DestSwitch />
        {!s.importDir && <button className="btn primary" onClick={() => go({ id: "settings" })}>Configurar carpetas</button>}
        {s.jellyfinUrl && s.jellyfinKey && (
          <button className="btn" onClick={() => jellyfinScan(s.jellyfinUrl, s.jellyfinKey).then(() => toast("Jellyfin está escaneando la biblioteca", "ok")).catch((e) => toast(errText(e), "err"))}>
            <RefreshCw size={15} /> Escanear Jellyfin
          </button>
        )}
        {items.length > active.length && (
          <button className="btn" onClick={() => downloads.set({ items: active })}><Trash2 size={15} /> Limpiar terminadas</button>
        )}
      </div>
      {tab === "offline" ? <OfflineList series={off} /> : items.length === 0 ? (
        <Empty icon="(￣▽￣)ノ" title="No hay descargas">
          <span>Abra una película, serie o episodio y pulse «Descargar».</span>
        </Empty>
      ) : (
        <AnimatePresence initial={false}>
          {items.map((d) => {
            const pct = d.total ? d.received / d.total : 0;
            const indet = ["extracting", "moving", "scanning", "queued"].includes(d.stage) || (d.stage === "downloading" && !d.total);
            return (
              <motion.div key={d.id} className="dl" layout initial={{ opacity: 0, y: -12 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, x: 40 }}>
                <div className="thumb">{d.poster ? <img loading="lazy" decoding="async" src={d.poster} referrerPolicy="no-referrer" alt="" /> : "🎞"}</div>
                <div style={{ minWidth: 0 }}>
                  <b style={{ display: "block", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{d.title}</b>
                  {!["done", "error", "cancelled"].includes(d.stage) && (
                    <div className={`bar ${indet ? "indet" : ""}`}><div style={{ width: `${pct * 100}%` }} /></div>
                  )}
                  <div className="stage">
                    <span className={d.stage === "done" ? "ok" : d.stage === "error" ? "err" : ""}>{LABEL[d.stage]}</span>
                    {d.stage === "downloading" && (d.fileName.endsWith(".cbz") ? <> · página {d.received} de {d.total}</> : <> · {fmtBytes(d.received)}{d.total ? ` de ${fmtBytes(d.total)}` : ""} · {fmtBytes(d.speed)}/s</>)}
                    {d.message && <> · {d.message}</>}
                  </div>
                </div>
                <div className="row">
                  {d.path && <button className="icon-btn" title="Abrir carpeta" onClick={() => openPath(d.path!.replace(/[\\/][^\\/]*\.[^\\/.]+$/, ""))}><FolderOpen size={16} /></button>}
                  {active.includes(d) ? (
                    <button className="icon-btn" title="Cancelar" onClick={() => cancelDownload(d.id)}><X size={16} /></button>
                  ) : (
                    <button className="icon-btn" title="Quitar" onClick={() => downloads.set((st) => ({ items: st.items.filter((x) => x.id !== d.id) }))}><Trash2 size={15} /></button>
                  )}
                </div>
              </motion.div>
            );
          })}
        </AnimatePresence>
      )}
    </PageWrap>
  );
}

/** Lo guardado en este equipo: leer o ver sin internet. */
function OfflineList({ series }: { series: OffSeries[] }) {
  const s = settings.use();
  const off = offline.use();
  const [open, setOpen] = useState<string | null>(null);
  const visible = series.filter((x) => !x.adult || s.showH);
  if (!visible.length) {
    return (
      <Empty icon="(・ω・)ノ" title="Aún no hay nada descargado">
        <span>Elija «Descargar en: Este equipo» y descargue capítulos o episodios para verlos sin internet.</span>
      </Empty>
    );
  }
  const openItem = (x: OffSeries, it: OffItem) => {
    if (it.video) play({ url: fileUrl(it.path), title: x.title, subtitle: it.name, key: `off:${it.path}` });
    else ui.set({ overlay: { kind: "offreader", title: x.title, chapter: it.name, path: it.path } });
  };
  const seen = seenBytes(visible);
  return (
    <div className="off-grid">
      <div className="toggle-row" style={{ marginBottom: 6 }}>
        <div>Borrar al terminar de ver o leer<small>Episodios vistos al 90 % y capítulos leídos hasta la última página, aquí en Descargados</small></div>
        <Switch on={!!off.autoDelete} onChange={(v) => offline.set({ autoDelete: v })} />
      </div>
      {seen > 0 && (
        <button className="btn danger" style={{ justifySelf: "start", marginBottom: 6 }} onClick={() => removeSeen().then(() => toast("Borrado lo ya visto o leído", "ok"))}>
          <Trash2 size={15} /> Borrar lo ya visto o leído ({fmtBytes(seen)})
        </button>
      )}
      {visible.map((x) => {
        const bytes = x.items.reduce((n, i) => n + (i.bytes ?? 0), 0);
        return (
          <div key={x.key}>
            <div className="off-series" onClick={() => setOpen(open === x.key ? null : x.key)}>
              <img src={fileUrl(`${x.dir}/cover.jpg`)} alt="" onError={(e) => ((e.target as HTMLImageElement).style.visibility = "hidden")} />
              <div style={{ minWidth: 0 }}>
                <b style={{ display: "block", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{x.title}</b>
                <small className="muted">{x.source} · {x.items.length} {x.manga ? "capítulos" : "episodios"} · {fmtBytes(bytes)}</small>
              </div>
              <button className="icon-btn" title="Borrar todo" onClick={(e) => { e.stopPropagation(); removeOffline(x).then(() => toast("Borrado de este equipo", "ok")); }}><Trash2 size={15} /></button>
            </div>
            {open === x.key && (
              <div className="off-items episodes">
                {x.items.map((it) => (
                  <div key={it.path} className="episode" onClick={() => openItem(x, it)}>
                    <div className="num" style={it.seen ? { opacity: 0.5 } : undefined}>{it.seen ? <Check size={14} /> : it.video ? <Play size={14} /> : <BookOpen size={14} />}</div>
                    <div className="t"><div>{it.name}</div><small>{it.video ? fmtBytes(it.bytes ?? 0) : `${it.pages ?? 0} páginas · ${fmtBytes(it.bytes ?? 0)}`}</small></div>
                    <button className="icon-btn" title="Borrar" onClick={(e) => { e.stopPropagation(); removeOffline(x, it); }}><Trash2 size={15} /></button>
                  </div>
                ))}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}

/** Lector de un capítulo guardado en este equipo. */
export function OfflineReader({ title, chapter, path }: { title: string; chapter: string; path: string }) {
  const [pages, setPages] = useState<string[] | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => { offlinePages(path).then(setPages).catch((e) => setErr(errText(e))); }, [path]);
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === "Escape" && ui.set({ overlay: null });
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  }, []);
  return (
    <motion.div className="player" style={{ overflowY: "auto", display: "block", background: "#08080c" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
      <div className="player-top" style={{ position: "fixed" }}>
        <button className="icon-btn" onClick={() => ui.set({ overlay: null })}><X size={18} /></button>
        <div className="t"><b>{title}</b><small>{chapter}{pages && ` · ${pages.length} páginas`} · sin internet</small></div>
      </div>
      {err && <div className="empty err">{err}</div>}
      {!pages && !err && <Spinner label="Abriendo…" />}
      <div className="reader">
        {pages?.map((p) => <img key={p} src={fileUrl(p)} alt="" loading="lazy" decoding="async" />)}
        {!!pages?.length && <EndMark onSeen={() => markSeen(path)} />}
      </div>
    </motion.div>
  );
}

/** Marca de final del capítulo: al verla, cuenta como leído. */
function EndMark({ onSeen }: { onSeen: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const io = new IntersectionObserver((e) => { if (e.some((x) => x.isIntersecting)) { onSeen(); io.disconnect(); } });
    io.observe(el);
    return () => io.disconnect();
  }, []);
  return <div ref={ref} style={{ height: 1 }} />;
}
