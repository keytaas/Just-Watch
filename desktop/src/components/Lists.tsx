import { AnimatePresence, motion } from "framer-motion";
import { Check, Heart, ListPlus, Plus, Star } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { library } from "../lib/store";
import { createList, inList, toggleFav, toggleInList, type SavedRef } from "../lib/lists";
import { errText, toast } from "../lib/ui";
import { isFavourite, myScore, setScore, toggleFavourite, type MediaKind } from "../lib/anilist";
import { settings } from "../lib/store";

/** Estrella de favorito en AniList. */
export function AniListStar({ title, type }: { title: string; type: MediaKind }) {
  const token = settings.use().anilistToken;
  const [fav, setFav] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => { if (token && title) isFavourite(title, type).then(setFav).catch(() => {}); }, [title, token]);
  if (!token) return null;
  const click = async () => {
    setBusy(true);
    try {
      const name = await toggleFavourite(title, type);
      setFav(!fav);
      toast(`${!fav ? "Favorito en AniList" : "Quitado de favoritos en AniList"}: ${name}`, "ok");
    } catch (e) {
      toast(errText(e), "err");
    } finally {
      setBusy(false);
    }
  };
  return (
    <motion.button className="icon-btn" title="Favorito en AniList" onClick={click} disabled={busy} whileTap={{ scale: 0.85 }} style={{ opacity: busy ? 0.5 : 1 }}>
      <Star size={17} fill={fav ? "#f5c542" : "none"} color={fav ? "#f5c542" : "currentColor"} />
    </motion.button>
  );
}

/** Puntuación del 1 al 10 en AniList. */
export function AniListScore({ title, type }: { title: string; type: MediaKind }) {
  const token = settings.use().anilistToken;
  const [score, set] = useState(0);
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => { if (token && title) myScore(title, type).then(set).catch(() => {}); }, [title, token]);
  if (!token) return null;
  const pick = async (n: number) => {
    setOpen(false);
    setBusy(true);
    try {
      const name = await setScore(title, type, n);
      set(n);
      toast(n ? `Puntuado en AniList con ${n}/10: ${name}` : `Nota quitada en AniList: ${name}`, "ok");
    } catch (e) {
      toast(errText(e), "err");
    } finally {
      setBusy(false);
    }
  };
  return (
    <div style={{ position: "relative" }}>
      <motion.button className="icon-btn" title="Puntuar en AniList" onClick={() => setOpen(!open)} disabled={busy} whileTap={{ scale: 0.85 }}
        style={{ opacity: busy ? 0.5 : 1, width: "auto", padding: "0 10px", gap: 4, fontWeight: 700, fontSize: 13 }}>
        <Star size={14} fill={score ? "#7aa2ff" : "none"} color={score ? "#7aa2ff" : "currentColor"} />
        {score ? `${score}/10` : "Puntuar"}
      </motion.button>
      <AnimatePresence>
        {open && (
          <motion.div initial={{ opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -4 }}
            style={{ position: "absolute", top: "calc(100% + 6px)", right: 0, zIndex: 30, background: "var(--surface2)", border: "1px solid var(--border)", borderRadius: 12, boxShadow: "0 10px 30px rgba(0,0,0,.45)", display: "grid", gridTemplateColumns: "repeat(5, 34px)", gap: 4, padding: 8 }}>
            {[1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map((n) => (
              <button key={n} className={`btn${n === score ? " primary" : ""}`} style={{ padding: "6px 0", minWidth: 0 }} onClick={() => pick(n)}>{n}</button>
            ))}
            {score > 0 && <button className="btn" style={{ gridColumn: "1 / -1", padding: "6px 0" }} onClick={() => pick(0)}>Quitar nota</button>}
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

/** Corazón de favoritos para cualquier entrada guardable. */
export function FavButton({ r }: { r: SavedRef }) {
  const fav = !!library.use().favorites[r.key];
  return (
    <motion.button className="icon-btn" onClick={() => toggleFav(r)} title={fav ? "Quitar de Mi lista" : "Me gusta"} whileTap={{ scale: 0.85 }}>
      <motion.span key={String(fav)} initial={{ scale: 0.4 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 500, damping: 18 }} style={{ display: "grid" }}>
        <Heart size={17} fill={fav ? "var(--accent)" : "none"} color={fav ? "var(--accent)" : "currentColor"} />
      </motion.span>
    </motion.button>
  );
}

/** Botón «Añadir a lista» con menú desplegable y creación rápida. */
export function AddToList({ r }: { r: SavedRef }) {
  const lists = library.use().lists ?? [];
  const [open, setOpen] = useState(false);
  const [name, setName] = useState("");
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const h = (e: MouseEvent) => ref.current && !ref.current.contains(e.target as Node) && setOpen(false);
    window.addEventListener("mousedown", h);
    return () => window.removeEventListener("mousedown", h);
  }, [open]);
  const any = lists.some((l) => inList(l, r.key));
  const create = () => {
    const n = name.trim();
    if (!n) return;
    createList(n, r);
    setName("");
    toast(`Añadido a «${n}»`, "ok");
  };
  return (
    <div ref={ref} style={{ position: "relative" }}>
      <button className="icon-btn" onClick={() => setOpen((o) => !o)} title="Añadir a lista">
        <ListPlus size={17} color={any ? "var(--accent)" : "currentColor"} />
      </button>
      <AnimatePresence>
        {open && (
          <motion.div className="list-menu" initial={{ opacity: 0, y: -6, scale: 0.97 }} animate={{ opacity: 1, y: 0, scale: 1 }} exit={{ opacity: 0, y: -6, scale: 0.97 }} transition={{ duration: 0.15 }}>
            <div className="list-menu-head">Añadir a lista</div>
            {lists.length === 0 && <div className="list-menu-empty">Aún no tiene listas.</div>}
            {lists.map((l) => (
              <button key={l.id} className="list-menu-item" onClick={() => toggleInList(l.id, r)}>
                <span>{l.name}</span>
                {inList(l, r.key) && <Check size={15} color="var(--accent)" />}
              </button>
            ))}
            <div className="list-menu-new">
              <input placeholder="Nueva lista…" value={name} onChange={(e) => setName(e.target.value)} onKeyDown={(e) => e.key === "Enter" && create()} />
              <button className="icon-btn" style={{ width: 32, height: 32 }} onClick={create}><Plus size={15} /></button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
