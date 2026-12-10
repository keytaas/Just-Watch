import { AnimatePresence, motion } from "framer-motion";
import { useEffect, useMemo, useState } from "react";
import { settings } from "../lib/store";

/**
 * Intro corta: index.html enseña la mascota fija mientras carga; al montar React seguimos desde
 * la misma imagen con ondas «Pulso», estrellas y un sonidito cósmico (~1,3 s). Un clic la salta.
 */
let played = false;

export function Splash() {
  const [show, setShow] = useState(true);
  const stars = useMemo(
    () => Array.from({ length: 45 }, () => ({ x: Math.random() * 100, y: Math.random() * 100, s: 6 + Math.random() * 10, d: Math.random() * 0.5 })),
    [],
  );

  useEffect(() => {
    document.getElementById("boot")?.remove();
    if (!played && settings.get().splashSound !== false) {
      played = true;
      const a = new Audio("/splash.m4a");
      a.volume = 0.6;
      a.play().catch(() => {}); // si el sistema no deja sonar sin un toque, se queda sin sonido
    }
    const t = setTimeout(() => setShow(false), 1100);
    return () => clearTimeout(t);
  }, []);

  return (
    <AnimatePresence>
      {show && (
        <motion.div className="splash" onClick={() => setShow(false)} exit={{ opacity: 0 }} transition={{ duration: 0.3 }}>
          {stars.map((st, i) => (
            <motion.span
              key={i}
              className="splash-star"
              style={{ left: `${st.x}%`, top: `${st.y}%`, fontSize: st.s }}
              initial={{ opacity: 0, scale: 0.2 }}
              animate={{ opacity: 0.9, scale: 1 }}
              transition={{ duration: 0.5, delay: st.d }}
            >✦</motion.span>
          ))}
          {[0, 1, 2].map((i) => (
            <motion.div
              key={i}
              className="splash-ring"
              initial={{ scale: 1, opacity: 0.9 }}
              animate={{ scale: 2.2, opacity: 0 }}
              transition={{ duration: 1, delay: i * 0.18, ease: "easeOut" }}
            />
          ))}
          <motion.img
            src="/mascot.png"
            className="splash-mascot"
            alt=""
            initial={{ scale: 1, filter: "drop-shadow(0 0 0px #a855f7)" }}
            animate={{ scale: 1.06, filter: "drop-shadow(0 0 28px #a855f7)" }}
            transition={{ type: "spring", stiffness: 300, damping: 10 }}
          />
        </motion.div>
      )}
    </AnimatePresence>
  );
}
