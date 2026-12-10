import { motion } from "framer-motion";
import { Check, Download, ThumbsUp } from "lucide-react";
import { useState } from "react";
import { errText, toast } from "../lib/ui";
import { rate, sendToMaster } from "../lib/ytmusic";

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

