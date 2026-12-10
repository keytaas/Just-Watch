import { AnimatePresence, motion } from "framer-motion";
import { useEffect, useMemo, useState } from "react";
import { settings } from "../lib/store";

let played = false;

/** Ancho (en %) al que llegó la barra de index.html, para seguir desde ahí. */
function bootProgress(): number {
  const bar = document.querySelector<HTMLElement>("#boot .bar");
  const fill = document.querySelector<HTMLElement>("#boot .bar i");
  if (!bar || !fill || !bar.clientWidth) return 15;
  return Math.round((fill.getBoundingClientRect().width / bar.getBoundingClientRect().width) * 100);
}

/**
 * Intro corta: index.html enseña a Lyra y «Now loading…» mientras carga; al montar React seguimos
 * desde la misma imagen con destellos, ondas «Pulso», el sonidito cósmico y la barra hasta el 100 %
 * (~1,2 s); luego se desliza hacia arriba y descubre la app. Un clic la salta.
 */
export function Splash() {
  const [show, setShow] = useState(true);
  const [from] = useState(bootProgress);
  const stars = useMemo(
    () => Array.from({ length: 36 }, () => ({ x: Math.random() * 100, y: Math.random() * 100, s: 8 + Math.random() * 10, d: Math.random() * 0.5 })),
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
    const t = setTimeout(() => setShow(false), 1200);
    return () => clearTimeout(t);
  }, []);

  return (
    <AnimatePresence>
      {show && (
        <motion.div className="splash" onClick={() => setShow(false)} exit={{ y: "-100%" }} transition={{ duration: 0.55, ease: [0.7, 0, 0.2, 1] }}>
          <motion.div className="lyra-bg" initial={{ scale: 1 }} animate={{ scale: 1.04 }} transition={{ duration: 1.4, ease: "easeOut" }} />
          {stars.map((st, i) => (
            <motion.span
              key={i}
              className="splash-star"
              style={{ left: `${st.x}%`, top: `${st.y}%`, fontSize: st.s }}
              initial={{ opacity: 0, scale: 0.1 }}
              animate={{ opacity: 0.9, scale: 1 }}
              transition={{ duration: 0.45, delay: st.d }}
            >✦</motion.span>
          ))}
          {[0, 1].map((i) => (
            <motion.div
              key={i}
              className="splash-ring"
              initial={{ scale: 0.6, opacity: 0.8 }}
              animate={{ scale: 4, opacity: 0 }}
              transition={{ duration: 1.1, delay: i * 0.2, ease: "easeOut" }}
            />
          ))}
          {/* Lyra recortada encima: los destellos y las ondas quedan detrás de ella. */}
          <motion.div className="lyra-bg lyra-fg" initial={{ scale: 1 }} animate={{ scale: 1.04 }} transition={{ duration: 1.4, ease: "easeOut" }} />
          <div className="loading">
            Now loading…
            <div className="bar">
              <motion.i initial={{ width: `${from}%` }} animate={{ width: "100%" }} transition={{ duration: 1.1, ease: "easeInOut" }} />
            </div>
          </div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
