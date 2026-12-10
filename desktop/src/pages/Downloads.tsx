import { AnimatePresence, motion } from "framer-motion";
import { FolderOpen, RefreshCw, Trash2, X } from "lucide-react";
import { openPath } from "@tauri-apps/plugin-opener";
import { Empty, PageWrap } from "../components/common";
import { cancelDownload, downloads, fmtBytes, jellyfinScan, type Stage } from "../lib/native";
import { settings } from "../lib/store";
import { errText, go, toast } from "../lib/ui";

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

  return (
    <PageWrap>
      <div className="eyebrow">● Carpeta de importación → Jellyfin</div>
      <h1 className="page-title">Descargas</h1>
      <p className="page-sub">
        {s.importDir ? <>Se guardan en <b>{s.importDir}</b>{s.libraryDir && <> y terminan en <b>{s.libraryDir}</b></>}.</> : "Aún no ha elegido la carpeta de importación."}
      </p>
      <div className="toolbar">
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
      {items.length === 0 ? (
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
