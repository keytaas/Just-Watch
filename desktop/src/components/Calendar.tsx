import { motion } from "framer-motion";
import { Bell } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { airingBetween, airingState, airingTitle, follows, type Airing } from "../lib/airing";
import { settings } from "../lib/store";
import { errText, go } from "../lib/ui";
import { Empty, Spinner, Switch, Tabs } from "./common";

const DAY = 86400;
const dayStart = (offset: number) => { const d = new Date(); d.setHours(0, 0, 0, 0); return Math.floor(d.getTime() / 1000) + offset * DAY; };
const dayLabel = (i: number) => i === 0 ? "Hoy" : i === 1 ? "Mañana" : new Date(dayStart(i) * 1000).toLocaleDateString("es", { weekday: "short", day: "numeric" });
const hour = (t: number) => new Date(t * 1000).toLocaleTimeString("es", { hour: "2-digit", minute: "2-digit" });

/** Calendario de estrenos de la semana (AniList), con lo que sigue destacado. */
export function AiringCalendar() {
  const s = settings.use();
  const alerts = airingState.use().alerts;
  const [day, setDay] = useState("0");
  const [mine, setMine] = useState(!!s.anilistToken);
  const [list, setList] = useState<Airing[] | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    setList(null);
    setErr("");
    const i = Number(day);
    airingBetween(dayStart(i) - 1, dayStart(i + 1)).then(setList).catch((e) => setErr(errText(e)));
  }, [day, s.anilistToken]);
  const shown = useMemo(() => (list ?? []).filter((a) => (!a.media.isAdult || s.showH) && (!mine || follows(a))), [list, mine, s.showH]);
  return (
    <div>
      <Tabs id="cal" value={day} onChange={setDay} options={Array.from({ length: 7 }, (_, i) => ({ id: String(i), label: dayLabel(i) }))} />
      {!!s.anilistToken && (
        <div className="row" style={{ gap: 18, margin: "10px 0", flexWrap: "wrap" }}>
          <label className="row" style={{ gap: 8 }}><Switch on={mine} onChange={setMine} /> Solo lo que sigo</label>
          <label className="row" style={{ gap: 8 }}><Switch on={alerts} onChange={(v) => airingState.set({ alerts: v })} /> <Bell size={14} /> Avisarme de episodios y capítulos nuevos («Viendo», «Leyendo» y «Volviendo a ver»)</label>
        </div>
      )}
      {err ? <p className="err">{err}</p> : !list ? <Spinner /> : shown.length === 0 ? (
        <Empty icon="(・・ )" title={mine ? "Nada de lo que sigue se estrena este día" : "No hay estrenos este día"} />
      ) : (
        <div className="episodes">
          {shown.map((a, i) => (
            <motion.div key={`${a.media.id}-${a.episode}`} className="episode" initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: Math.min(i, 12) * 0.02 }}
              onClick={() => go({ id: "search", q: airingTitle(a) })} style={{ cursor: "pointer" }}>
              <img src={a.media.coverImage.large} alt="" loading="lazy" style={{ width: 42, height: 58, objectFit: "cover", borderRadius: 8 }} />
              <div className="t">
                <div>{airingTitle(a)}{follows(a) && <span style={{ color: "#7aa2ff", marginLeft: 8, fontSize: 12 }}>● en su lista</span>}</div>
                <small>Episodio {a.episode} · {hour(a.airingAt)}{a.airingAt * 1000 < Date.now() ? " · ya salió" : ""}</small>
              </div>
            </motion.div>
          ))}
        </div>
      )}
    </div>
  );
}
