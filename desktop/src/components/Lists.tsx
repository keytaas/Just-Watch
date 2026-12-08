import { AnimatePresence, motion } from "framer-motion";
import { Check, Heart, ListPlus, Plus, Star } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { library } from "../lib/store";
import { createList, inList, toggleFav, toggleInList, type SavedRef } from "../lib/lists";
import { errText, toast } from "../lib/ui";
import { isFavourite, toggleFavourite, type MediaKind } from "../lib/anilist";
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
