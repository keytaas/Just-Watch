import { motion, Reorder } from "framer-motion";
import { ArrowLeft, ListVideo, Pencil, Play, Plus, Trash2, X } from "lucide-react";
import { useState } from "react";
import { Card, Empty, PageWrap, Shelf } from "../components/common";
import { createList, deleteList, favToRef, hiddenRef, openRef, renameList, setEntries, type SavedRef, type UserList } from "../lib/lists";
import { library, settings } from "../lib/store";
import { go, play, ui } from "../lib/ui";

const kindLabel = (r: SavedRef) =>
  r.type === "ext" ? "Fuente integrada" : r.item?.kind === "movie" ? "Película" : r.item?.kind === "series" ? "Serie" : r.item?.kind === "live" ? "Canal" : "Vídeo";

/** Página «Mi lista»: favoritos y listas propias. */
export function ListsPage() {
  const lib = library.use();
  settings.use();
  ui.use();
  const lists = lib.lists ?? [];
  const continuing = lib.history.filter((h) => h.duration && h.position / h.duration < 0.95).slice(0, 20);
  const favs = Object.entries(lib.favorites).map(([k, f]) => favToRef(k, f)).filter((r) => !hiddenRef(r));
  const [name, setName] = useState("");
  const create = () => {
    const n = name.trim();
    if (!n) return;
    createList(n);
    setName("");
  };

  return (
    <PageWrap>
      <h1 className="page-title">Mi biblioteca</h1>
      {continuing.length > 0 && (
        <>
          <div className="row-head"><h2>Continuar viendo</h2></div>
          <Shelf className="hscroll" style={{ marginBottom: 24 }}>
            {continuing.map((h, i) => <Card key={h.key} index={i} title={h.title} sub={h.subtitle} src={h.poster} shape="wide" progress={h.position / h.duration} onClick={() => play(h.play)} />)}
          </Shelf>
        </>
      )}
      <div className="row-head"><h2>Mis listas</h2></div>
      <div className="row" style={{ marginBottom: 18 }}>
        <input className="input" style={{ maxWidth: 280 }} placeholder="Nombre de la nueva lista" value={name} onChange={(e) => setName(e.target.value)} onKeyDown={(e) => e.key === "Enter" && create()} />
        <button className="btn primary" onClick={create}><Plus size={16} /> Crear lista</button>
      </div>
      {lists.length > 0 ? (
        <div className="lists-grid" style={{ marginBottom: 30 }}>
          {lists.map((l, i) => <ListTile key={l.id} l={l} i={i} />)}
        </div>
      ) : (
        <p className="hint" style={{ marginBottom: 30 }}>Cree una lista y añada títulos con el botón de lista en cada ficha.</p>
      )}
      <div className="row-head"><h2>Me gusta</h2></div>
      {favs.length === 0 ? (
        <Empty icon="(´｡• ᵕ •｡`)" title="Aún no hay nada aquí"><span>Toque el corazón en cualquier ficha para guardarla.</span></Empty>
      ) : (
        <div className="grid">
          {favs.map((r, i) => <Card key={r.key} index={i} title={r.title} sub={kindLabel(r)} src={r.poster} onClick={() => openRef(r)} />)}
        </div>
      )}
    </PageWrap>
  );
}

function ListTile({ l, i }: { l: UserList; i: number }) {
  const visible = l.entries.filter((e) => !hiddenRef(e));
  const covers = visible.filter((e) => e.poster).slice(0, 4);
  return (
    <motion.div className="list-tile" initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: i * 0.04 }} whileHover={{ y: -6 }} onClick={() => go({ id: "list", listId: l.id })}>
      <div className={`list-cover ${covers.length < 4 ? "single" : ""}`}>
        {covers.length >= 4 ? covers.map((c) => <img loading="lazy" decoding="async" key={c.key} src={c.poster} alt="" referrerPolicy="no-referrer" />)
          : covers[0] ? <img loading="lazy" decoding="async" src={covers[0].poster} alt="" referrerPolicy="no-referrer" /> : <ListVideo size={44} color="white" />}
      </div>
      <div className="card-title">{l.name}</div>
      <div className="card-sub">{visible.length} títulos</div>
    </motion.div>
  );
}

/** Una lista: reordenar arrastrando, quitar, renombrar, borrar. */
export function ListPage({ listId }: { listId: string }) {
  const lib = library.use();
  settings.use();
  ui.use();
  const l = (lib.lists ?? []).find((x) => x.id === listId);
  const [editing, setEditing] = useState(false);
  const [name, setName] = useState(l?.name ?? "");
  if (!l) return <PageWrap><Empty icon="(・・;)" title="Esta lista ya no existe" /></PageWrap>;
  const entries = l.entries;
  const first = entries.find((e) => !hiddenRef(e));

  return (
    <PageWrap>
      <button className="btn small" onClick={() => go({ id: "lists" })} style={{ marginBottom: 14 }}><ArrowLeft size={14} /> Mi biblioteca</button>
      <div className="row" style={{ alignItems: "center", marginBottom: 18 }}>
        {editing ? (
          <>
            <input className="input" style={{ maxWidth: 320 }} value={name} autoFocus onChange={(e) => setName(e.target.value)}
              onKeyDown={(e) => { if (e.key === "Enter" && name.trim()) { renameList(l.id, name.trim()); setEditing(false); } }} />
            <button className="btn small" onClick={() => { if (name.trim()) renameList(l.id, name.trim()); setEditing(false); }}>Guardar</button>
          </>
        ) : (
          <h1 className="page-title" style={{ margin: 0 }}>{l.name}</h1>
        )}
        <div style={{ flex: 1 }} />
        {first && <button className="btn primary" onClick={() => openRef(first)}><Play size={16} fill="currentColor" /> Abrir el primero</button>}
        <button className="icon-btn" title="Renombrar" onClick={() => { setName(l.name); setEditing(true); }}><Pencil size={16} /></button>
        <button className="icon-btn" title="Borrar lista" onClick={() => { if (confirm(`¿Borrar la lista «${l.name}»?`)) { deleteList(l.id); go({ id: "lists" }); } }}><Trash2 size={16} /></button>
      </div>
      {entries.length === 0 ? (
        <Empty icon="(｡•́︿•̀｡)" title="Lista vacía"><span>Abra cualquier ficha y use el botón de lista para añadirla.</span></Empty>
      ) : (
        <>
          <p className="hint" style={{ marginBottom: 10 }}>Arrastre para reordenar.</p>
          <Reorder.Group axis="y" values={entries} onReorder={(v) => setEntries(l.id, v)} style={{ listStyle: "none", padding: 0, margin: 0 }}>
            {entries.map((e) => (
              <Reorder.Item key={e.key} value={e} className="list-row" whileDrag={{ scale: 1.02, boxShadow: "0 16px 40px rgba(0,0,0,0.45)" }}>
                {hiddenRef(e) ? <div className="ph" /> : e.poster ? <img loading="lazy" decoding="async" src={e.poster} alt="" referrerPolicy="no-referrer" draggable={false} /> : <div className="ph" />}
                <div className="t" onClick={() => !hiddenRef(e) && openRef(e)} style={{ cursor: "pointer" }}>
                  <div>{hiddenRef(e) ? "Contenido +18 oculto" : e.title}</div>
                  <small>{kindLabel(e)}</small>
                </div>
                <button className="icon-btn" title="Quitar" onClick={() => setEntries(l.id, entries.filter((x) => x.key !== e.key))}><X size={15} /></button>
              </Reorder.Item>
            ))}
          </Reorder.Group>
        </>
      )}
    </PageWrap>
  );
}
