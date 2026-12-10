import { motion } from "framer-motion";
import { LogIn, Minus, Plus } from "lucide-react";
import { useEffect, useState } from "react";
import { Card, Empty, PageWrap, Spinner, Tabs } from "../components/common";
import { AiringCalendar } from "../components/Calendar";
import { anilistLogin, myList, saveProgress, viewer, type ListEntry, type Viewer } from "../lib/anilist";
import { settings } from "../lib/store";
import { errText, go, toast } from "../lib/ui";

const STATUSES = [
  { id: "CURRENT", label: "Viendo" },
  { id: "PLANNING", label: "Pendiente" },
  { id: "COMPLETED", label: "Completado" },
  { id: "PAUSED", label: "En pausa" },
  { id: "CAL", label: "Calendario" },
];

export function AniListPage() {
  const s = settings.use();
  const [me, setMe] = useState<Viewer | null>(null);
  const [status, setStatus] = useState("CURRENT");
  const [list, setList] = useState<ListEntry[] | null>(null);
  const [err, setErr] = useState("");

  useEffect(() => {
    if (s.anilistToken) viewer().then(setMe).catch((e) => setErr(errText(e)));
  }, [s.anilistToken]);
  useEffect(() => {
    if (!me || status === "CAL") return;
    setList(null);
    myList(me.id, status).then(setList).catch((e) => setErr(errText(e)));
  }, [me, status]);

  const bump = async (e: ListEntry, d: number) => {
    const p = Math.max(0, e.progress + d);
    setList((l) => l!.map((x) => (x.id === e.id ? { ...x, progress: p } : x)));
    try {
      await saveProgress(e.media.id, p, e.media.episodes);
    } catch (x) {
      toast(errText(x), "err");
    }
  };

  if (!s.anilistToken)
    return (
      <PageWrap>
        <div className="eyebrow">● AniList</div>
        <h1 className="page-title">Mi anime</h1>
        <Empty icon="(ﾉ◕ヮ◕)ﾉ*:･ﾟ✧" title="Conecte AniList">
          <span style={{ maxWidth: 480 }}>Cada vez que termine un episodio de anime, Just-Play lo marcará en su lista.</span>
          {s.anilistClientId ? (
            <button className="btn primary" onClick={() => anilistLogin(s.anilistClientId).catch((e) => toast(errText(e), "err"))}><LogIn size={16} /> Iniciar sesión con AniList</button>
          ) : (
            <button className="btn primary" onClick={() => go({ id: "settings" })}>Poner Client ID en Ajustes</button>
          )}
        </Empty>
      </PageWrap>
    );

  return (
    <PageWrap>
      {me ? (
        <motion.div className="hero" style={{ height: 200 }} initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
          {me.bannerImage && <img loading="lazy" decoding="async" className="bg" src={me.bannerImage} alt="" />}
          <div className="veil" />
          <div className="content row" style={{ bottom: 28, gap: 18 }}>
            <img loading="lazy" decoding="async" src={me.avatar.large} alt="" style={{ width: 84, height: 84, borderRadius: 20, boxShadow: "0 10px 30px rgba(0,0,0,.5)" }} />
            <div>
              <div className="eyebrow">● AniList</div>
              <h1 style={{ fontSize: 32, margin: "4px 0" }}>{me.name}</h1>
              <span className="muted">{me.statistics.anime.count} animes · {me.statistics.anime.episodesWatched} episodios · {Math.round(me.statistics.anime.minutesWatched / 60 / 24)} días</span>
            </div>
          </div>
        </motion.div>
      ) : err ? <p className="err">{err}</p> : <Spinner />}
      <div style={{ height: 18 }} />
      <Tabs id="al" value={status} onChange={setStatus} options={STATUSES} />
      {status === "CAL" ? <AiringCalendar /> : !list ? <Spinner /> : list.length === 0 ? <Empty icon="(・・ )" title="Lista vacía" /> : (
        <div className="grid">
          {list.map((e, i) => (
            <div key={e.id}>
              <Card index={i} title={e.media.title.english || e.media.title.romaji} src={e.media.coverImage.large} progress={e.media.episodes ? e.progress / e.media.episodes : undefined}
                sub={`${e.progress}${e.media.episodes ? ` / ${e.media.episodes}` : ""} episodios${e.media.nextAiringEpisode ? ` · ep ${e.media.nextAiringEpisode.episode} en ${Math.ceil(e.media.nextAiringEpisode.timeUntilAiring / 86400)} d` : ""}`} />
              <div className="row" style={{ marginTop: 6 }}>
                <button className="icon-btn" style={{ width: 30, height: 30 }} onClick={() => bump(e, -1)}><Minus size={14} /></button>
                <button className="icon-btn" style={{ width: 30, height: 30 }} onClick={() => bump(e, 1)}><Plus size={14} /></button>
              </div>
            </div>
          ))}
        </div>
      )}
    </PageWrap>
  );
}
