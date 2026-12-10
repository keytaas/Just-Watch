import { motion } from "framer-motion";
import { Check, Download, ThumbsUp } from "lucide-react";
import { useState } from "react";
import { errText, toast } from "../lib/ui";
import { rate, sendToMaster, type Song } from "../lib/ytmusic";
import { useRomaji } from "../lib/romaji";
import { CopyButton } from "./common";

export const likedIds = new Set<string>();

export function LikeButton({ id }: { id: string }) {
  const [on, setOn] = useState(likedIds.has(id));
  const toggle = async (e: React.MouseEvent) => {
    e.stopPropagation();
    const next = !on;
    setOn(next);
    try {
      await rate(id, next);
      if (next) likedIds.add(id); else likedIds.delete(id);
    } catch (x) {
      setOn(!next);
      toast(errText(x), "err");
    }
  };
  return (
    <motion.button className="icon-btn" style={{ width: 32, height: 32 }} whileTap={{ scale: 0.8 }} onClick={toggle} title={on ? "Quitar «Me gusta»" : "Me gusta"}>
      <ThumbsUp size={14} fill={on ? "var(--accent)" : "none"} color={on ? "var(--accent)" : "currentColor"} />
    </motion.button>
  );
}

export const sentIds = new Set<string>();

/** «Descargar»: la añade a la lista máster de YouTube; MeTube la descarga. */
export function DownloadButton({ id }: { id: string }) {
  const [state, setState] = useState<"idle" | "busy" | "done">(sentIds.has(id) ? "done" : "idle");
  const go = async (e: React.MouseEvent) => {
    e.stopPropagation();
    if (state !== "idle") return;
    setState("busy");
    try {
      await sendToMaster(id);
      sentIds.add(id);
      setState("done");
      toast("Añadida a su lista máster: MeTube la descargará", "ok");
    } catch (x) {
      setState("idle");
      toast(errText(x), "err");
    }
  };
  return (
    <motion.button className="icon-btn" style={{ width: 32, height: 32 }} whileTap={{ scale: 0.8 }} onClick={go} title={state === "done" ? "Ya está en la lista máster" : "Descargar (lista máster)"}>
      {state === "busy" ? <div className="spinner" style={{ width: 14, height: 14, borderWidth: 2, margin: 0 }} /> : state === "done" ? <Check size={14} color="var(--accent)" /> : <Download size={14} />}
    </motion.button>
  );
}


/** Texto en romaji si lleva japonés (el original queda en el tooltip). */
export function Rom({ text }: { text?: string }) {
  const r = useRomaji(text);
  return <span title={r && r !== text ? text : undefined}>{r ?? text}</span>;
}

/** Título y artista de una canción en romaji, con el título original pequeño debajo. */
export function SongText({ s, extra }: { s: Song; extra?: string }) {
  const t = useRomaji(s.title);
  const a = useRomaji(s.artist);
  const orig = t && t !== s.title ? s.title : null;
  return (
    <>
      <b title={orig ?? undefined}>{t ?? s.title}</b>
      <small>{[a ?? s.artist, extra].filter(Boolean).join(" · ")}{orig && <span className="orig-name"> · {orig}</span>}</small>
    </>
  );
}

/** «Copiar nombre» de una canción: romaji u original. */
export function SongCopy({ s, size = 14 }: { s: Song; size?: number }) {
  const t = useRomaji(s.title) ?? s.title;
  const a = useRomaji(s.artist) ?? s.artist;
  const join = (x: string, y?: string) => (y ? `${x} - ${y}` : x);
  return <CopyButton text={join(t, a)} alt={join(s.title, s.artist)} size={size} />;
}
