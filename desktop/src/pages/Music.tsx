import { motion } from "framer-motion";
import { ArrowLeft, Check, Download, LogIn, LogOut, Music2, Play, RefreshCw, Search as SearchIcon, ThumbsUp } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { CopyButton, Empty, PageWrap, Spinner, Tabs, Shelf } from "../components/common";
import { DownloadButton, LikeButton, likedIds, sentIds } from "../components/MusicButtons";
import { playSongs, useMusic, warmUpPlayer } from "../lib/musicplayer";
import { dataSaverOn } from "../lib/datasaver";
import { errText, toast } from "../lib/ui";
import { settings, type SourceConfig } from "../lib/store";
import { jfMusicHome, jfMusicSearch, jfMusicSongs, type JfTile } from "../lib/moresources";
import { account, artistRadio, homePage, mood, moods, queueOf, shelfStyle, type HomeChip, type MoodTile, search, searchYouTube, suggestions, type HomeItem, type HomeShelf, history, liked, playlists, playlistSongs, rate, sendToMaster, setDownloadList, downloadList, stats, ytm, ytmLogin, ytmLogout, ytmSetCookies, type Song, type YtPlaylist } from "../lib/ytmusic";

/** Elegir la lista de YouTube a la que van las descargas. */
function DownloadListPicker() {
  const [lists, setLists] = useState<YtPlaylist[] | null>(null);
  const [cur, setCur] = useState(downloadList().title ?? "máster");
  useEffect(() => { playlists().then(setLists).catch(() => setLists([])); }, []);
  return (
    <label className="row" style={{ gap: 8, fontSize: 13 }} title="«Descargar» añade la canción a esta lista; MeTube la baja">
      <Download size={15} className="muted" />
      <select className="input" style={{ width: "auto" }} value={lists?.find((l) => l.title === cur)?.id ?? ""} onChange={(e) => {
        const l = lists?.find((x) => x.id === e.target.value);
        if (l) { setDownloadList(l); setCur(l.title); sentIds.clear(); toast(`Las descargas irán a «${l.title}»`, "ok"); }
      }}>
        {!lists?.some((l) => l.title === cur) && <option value="">{cur}</option>}
        {lists?.map((l) => <option key={l.id} value={l.id}>{l.title}</option>)}
      </select>
    </label>
  );
}

function SongList({ songs }: { songs: Song[] }) {
  const m = useMusic();
  const playing = m.queue[m.index]?.videoId;
  let lastGroup: string | undefined;
  return (
    <div>
      {songs.map((s, i) => {
        const head = s.group && s.group !== lastGroup ? s.group : null;
        lastGroup = s.group;
        return (
          <div key={s.videoId + i}>
            {head && <div className="nav-label" style={{ paddingLeft: 10 }}>{head}</div>}
            <motion.div className={`song wide ${s.videoId === playing ? "active" : ""}`} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: Math.min(i, 25) * 0.015 }} onClick={() => playSongs(songs, i)}>
              <span className="n">{i + 1}</span>
              <img src={s.thumb || `https://i.ytimg.com/vi/${s.videoId}/mqdefault.jpg`} alt="" loading="lazy" referrerPolicy="no-referrer" />
              <div style={{ minWidth: 0 }}><b>{s.title}</b><small>{s.artist}{s.album ? ` · ${s.album}` : ""}</small></div>
              <small className="muted">{s.duration}</small>
              <CopyButton text={s.artist ? `${s.title} - ${s.artist}` : s.title} size={14} />
              {!s.src && <LikeButton id={s.videoId} />}
              {!s.src && <DownloadButton id={s.videoId} />}
            </motion.div>
          </div>
        );
      })}
    </div>
  );
}

/**
 * Inicio de Música: lo de YouTube Music (canciones directas, «Selección rápida», mixes) mezclado con un enfoque
 * como el de Spotify: filtros arriba, «Recientes», radios de artistas, álbumes y géneros. Más páginas al bajar.
 */
function Feed() {
  const yt = ytm.use();
  const [chip, setChip] = useState<HomeChip | null>(null);
  const [chips, setChips] = useState<HomeChip[]>([]);
  const [shelves, setShelves] = useState<HomeShelf[] | null>(null);
  const [recent, setRecent] = useState<HomeItem[]>([]);
  const [moodList, setMoods] = useState<MoodTile[]>([]);
  const [moodOpen, setMoodOpen] = useState<MoodTile | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    setShelves(null);
    setErr("");
    homePage(chip?.params, dataSaverOn() ? 1 : 4).then((p) => { setShelves(p.shelves); if (!chip || !chips.length) setChips(p.chips); }).catch((e) => { setErr(errText(e)); setShelves([]); });
  }, [chip]);
  useEffect(() => { moods().then(setMoods).catch(() => {}); warmUpPlayer(); }, []);
  useEffect(() => {
    if (!yt.loggedIn) return;
    Promise.all([playlists().catch(() => [] as YtPlaylist[]), history().catch(() => [] as Song[])]).then(([pl, h]) => {
      const items: HomeItem[] = [
        ...pl.slice(0, 4).map((p): HomeItem => ({ kind: "list", title: p.title, subtitle: p.subtitle, thumb: p.thumb, playlistId: p.id })),
        ...h.slice(0, 8).map((x): HomeItem => ({ kind: "song", song: x })),
      ];
      const seen = new Set<string>();
      setRecent(items.filter((i) => { const k = i.kind === "song" ? i.song.videoId : i.kind === "list" ? i.playlistId : i.kind; return !seen.has(k) && !!seen.add(k); }).slice(0, 8));
    });
  }, [yt.loggedIn]);

  const playItem = async (it: HomeItem) => {
    if (it.kind === "song" || it.kind === "video") return playSongs([it.song]);
    try {
      const id = it.kind === "artist" ? await artistRadio(it.id) : it.playlistId;
      if (!id) throw new Error("Este artista no tiene radio");
      const songs = await queueOf(id);
      if (!songs.length) throw new Error("Esta lista está vacía");
      playSongs(songs);
    } catch (e) { toast(errText(e), "err"); }
  };
  const info = (it: HomeItem) =>
    it.kind === "song" || it.kind === "video" ? { title: it.song.title, sub: it.song.artist, th: it.song.thumb }
    : it.kind === "artist" ? { title: it.name, sub: it.subtitle || "Artista", th: it.thumb }
    : { title: it.title, sub: it.subtitle, th: it.thumb };

  if (moodOpen) return <MoodPage mood={moodOpen} back={() => setMoodOpen(null)} play={playItem} info={info} />;

  const moodRow = moodList.length > 0 && (
    <section key="moods">
      <div className="row-head"><h2>Géneros y estados de ánimo</h2></div>
      <Shelf className="mood-row">
        {moodList.map((m) => (
          <motion.button key={m.params} className="mood-tile" whileHover={{ y: -3 }} style={{ background: `linear-gradient(135deg, ${m.color}, ${m.color}99)` }} onClick={() => setMoodOpen(m)}>{m.title}</motion.button>
        ))}
      </Shelf>
    </section>
  );

  return (
    <div>
      <div className="chip-row">
        <button className={`chip ${!chip ? "on" : ""}`} onClick={() => setChip(null)}>Todo</button>
        {chips.map((c) => <button key={c.params} className={`chip ${chip?.params === c.params ? "on" : ""}`} onClick={() => setChip(c)}>{c.title}</button>)}
      </div>
      {!chip && recent.length > 0 && (
        <div className="recent-grid">
          {recent.map((it, i) => { const x = info(it); return (
            <motion.div key={i} className="recent-tile" whileHover={{ scale: 1.02 }} onClick={() => playItem(it)}>
              {x.th ? <img src={x.th} alt="" loading="lazy" referrerPolicy="no-referrer" /> : <div className="ph" />}
              <b>{x.title}</b>
            </motion.div>
          ); })}
        </div>
      )}
      {err ? <p className="err">{err}</p> : !shelves ? <Spinner /> : !shelves.length ? <Empty icon="(・・;)" title="YouTube Music no devolvió recomendaciones" /> : shelves.map((sh, k) => {
        const style = shelfStyle(sh);
        const row = (
          <motion.section key={sh.title + k} initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: Math.min(k, 8) * 0.05 }}>
            <div className="row-head"><h2>{sh.title}</h2></div>
            {style === "songs" ? (
              <Shelf className="quick-grid">
                {sh.items.map((it, i) => { const x = info(it); return (
                  <div key={i} className="quick-row" onClick={() => playItem(it)}>
                    {x.th ? <img src={x.th} alt="" loading="lazy" referrerPolicy="no-referrer" /> : <div className="ph" />}
                    <div><b>{x.title}</b><small>{x.sub}</small></div>
                  </div>
                ); })}
              </Shelf>
            ) : (
              <Shelf className={`feed-row ${style}`}>
                {sh.items.map((it, i) => { const x = info(it); return (
                  <motion.div key={i} className={`feed-card ${it.kind}`} whileHover={{ y: -4 }} onClick={() => playItem(it)}>
                    <div className="cover">{x.th ? <img loading="lazy" decoding="async" src={x.th} alt="" referrerPolicy="no-referrer" /> : null}<div className="play"><Play size={16} fill="white" /></div></div>
                    <b>{x.title}</b>
                    <small>{x.sub}</small>
                  </motion.div>
                ); })}
              </Shelf>
            )}
          </motion.section>
        );
        return k === 2 && !chip ? [row, moodRow] : row;
      })}
      {shelves && shelves.length > 0 && shelves.length <= 2 && !chip && moodRow}
    </div>
  );
}

/** Un género o estado de ánimo: sus listas. */
function MoodPage({ mood: m, back, play, info }: { mood: MoodTile; back: () => void; play: (i: HomeItem) => void; info: (i: HomeItem) => { title: string; sub: string; th?: string } }) {
  const [sh, setSh] = useState<HomeShelf[] | null>(null);
  useEffect(() => { mood(m.params).then(setSh).catch(() => setSh([])); }, [m.params]);
  return (
    <div>
      <button className="btn small" onClick={back}><ArrowLeft size={15} /> Volver</button>
      <h2 style={{ margin: "14px 0" }}>{m.title}</h2>
      {!sh ? <Spinner /> : !sh.length ? <Empty icon="(・・;)" title="Sin listas" /> : sh.map((s, k) => (
        <section key={k}>
          <div className="row-head"><h2>{s.title}</h2></div>
          <div className="grid">
            {s.items.map((it, i) => { const x = info(it); return (
              <motion.div key={i} className="feed-card" whileHover={{ y: -4 }} onClick={() => play(it)}>
                <div className="cover">{x.th ? <img loading="lazy" src={x.th} alt="" referrerPolicy="no-referrer" /> : null}<div className="play"><Play size={16} fill="white" /></div></div>
                <b>{x.title}</b><small>{x.sub}</small>
              </motion.div>
            ); })}
          </div>
        </section>
      ))}
    </div>
  );
}

/** Buscar canciones en YouTube Music. */
function MusicSearch() {
  const [q, setQ] = useState(() => sessionStorage.getItem("jw.music.q") ?? "");
  const [sugg, setSugg] = useState<string[]>([]);
  const [res, setRes] = useState<Song[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [where, setWhere] = useState<"ytm" | "yt">(() => (sessionStorage.getItem("jw.music.where") as "yt") || "ytm");
  const timer = useRef<number | undefined>(undefined);
  const gen = useRef(0);
  const run = async (text: string, w = where) => {
    if (!text.trim()) return;
    clearTimeout(timer.current);
    gen.current++; // las sugerencias que lleguen tarde ya no se muestran
    setSugg([]);
    setBusy(true);
    sessionStorage.setItem("jw.music.q", text);
    try { setRes(await (w === "yt" ? searchYouTube(text) : search(text))); } catch (e) { toast(errText(e), "err"); setRes([]); }
    setBusy(false);
  };
  const pickWhere = (w: "ytm" | "yt") => { setWhere(w); sessionStorage.setItem("jw.music.where", w); if (q.trim()) run(q, w); };
  useEffect(() => { if (q) run(q); }, []);
  const type = (v: string) => {
    setQ(v);
    clearTimeout(timer.current);
    const g = ++gen.current;
    timer.current = window.setTimeout(() => { if (v.trim()) suggestions(v).then((l) => g === gen.current && setSugg(l)).catch(() => {}); else setSugg([]); }, 250);
  };
  return (
    <div>
      <form className="music-search" onSubmit={(e) => { e.preventDefault(); run(q); }}>
        <div className="row" style={{ gap: 8 }}>
          <input className="input grow" autoFocus value={q} onChange={(e) => type(e.target.value)} placeholder="Canciones, artistas, álbumes…" onBlur={() => setTimeout(() => setSugg([]), 150)} />
          <button className="btn primary" type="submit"><SearchIcon size={15} /> Buscar</button>
        </div>
        <div className="row" style={{ gap: 6, marginTop: 10 }}>
          <button type="button" className={`chip ${where === "ytm" ? "on" : ""}`} onClick={() => pickWhere("ytm")}>YouTube Music</button>
          <button type="button" className={`chip ${where === "yt" ? "on" : ""}`} onClick={() => pickWhere("yt")}>YouTube</button>
        </div>
        {sugg.length > 0 && !busy && (
          <div className="sugg panel">
            {sugg.map((t) => <button type="button" key={t} onMouseDown={() => { setQ(t); run(t); }}>{t}</button>)}
          </div>
        )}
      </form>
      {busy ? <Spinner /> : res === null ? <Empty icon="♪" title="Busque cualquier canción" /> : res.length === 0 ? <Empty icon="(・・;)" title="Sin resultados" /> : <SongList songs={res} />}
    </div>
  );
}

function Login() {
  const [manual, setManual] = useState(false);
  const [cookies, setCookies] = useState("");
  return (
    <Empty icon="♪(´▽｀)" title="Conecte su YouTube Music">
      <span style={{ maxWidth: 460 }}>Se abrirá una ventanita de Google. Inicie sesión una vez y JustWatch guardará la sesión para leer su historial y sus «Me gusta».</span>
      <button className="btn primary" onClick={() => ytmLogin().catch((e) => toast(errText(e), "err"))}><LogIn size={16} /> Iniciar sesión</button>
      <button className="link" onClick={() => setManual(!manual)}>¿Google no le deja entrar? Pegar cookies a mano</button>
      {manual && (
        <div className="panel" style={{ width: 520, textAlign: "left" }}>
          <p className="hint">En music.youtube.com, abra las herramientas de desarrollador → Red → cualquier petición «browse» → copie el valor de la cabecera <b>Cookie</b>.</p>
          <textarea className="input" style={{ width: "100%" }} value={cookies} onChange={(e) => setCookies(e.target.value)} placeholder="SAPISID=…; __Secure-3PAPISID=…; …" />
          <div style={{ marginTop: 10 }}><button className="btn" onClick={() => ytmSetCookies(cookies).catch((e) => toast(errText(e), "err"))}>Guardar</button></div>
        </div>
      )}
    </Empty>
  );
}

export function MusicPage() {
  const { loggedIn } = ytm.use();
  const hasServer = settings.use().sources.some((x) => x.kind === "jellyfin");
  const [tab, setTab] = useState<"feed" | "search" | "history" | "liked" | "lists" | "stats" | "server">("feed");
  const [lists, setLists] = useState<YtPlaylist[] | null>(null);
  const [open, setOpen] = useState<{ pl: YtPlaylist; songs: Song[] | null } | null>(null);
  const [hist, setHist] = useState<Song[] | null>(null);
  const [likes, setLikes] = useState<Song[] | null>(null);
  const [acc, setAcc] = useState<{ name: string; photo?: string; handle?: string } | null>(null);
  const [err, setErr] = useState("");

  const load = () => {
    setErr("");
    setHist(null);
    setLikes(null);
    account().then(setAcc).catch(() => {});
    history().then(setHist).catch((e) => { setErr(errText(e)); setHist([]); });
    liked().then((l) => { l.forEach((x) => likedIds.add(x.videoId)); setLikes(l); }).catch(() => setLikes([]));
    setLists(null);
    playlists().then(setLists).catch(() => setLists([]));
  };
  const openList = (pl: YtPlaylist) => {
    setOpen({ pl, songs: null });
    playlistSongs(pl.id).then((songs) => setOpen({ pl, songs })).catch((e) => { toast(errText(e), "err"); setOpen(null); });
  };
  useEffect(() => { if (loggedIn) load(); }, [loggedIn]);
  const st = useMemo(() => stats(hist ?? []), [hist]);

  if (!loggedIn) return (
    <PageWrap>
      <div className="eyebrow">● YouTube Music</div><h1 className="page-title">Música</h1>
      <Login />
      {hasServer && <><div className="row-head"><h2>Mi servidor</h2></div><ServerMusic /></>}
    </PageWrap>
  );

  return (
    <PageWrap>
      <div className="row" style={{ marginBottom: 18 }}>
        {acc?.photo ? <img loading="lazy" decoding="async" src={acc.photo} referrerPolicy="no-referrer" style={{ width: 56, height: 56, borderRadius: "50%" }} alt="" /> : <div className="brand-logo" style={{ width: 56, height: 56 }}><Music2 /></div>}
        <div className="grow">
          <div className="eyebrow">● YouTube Music</div>
          <h1 className="page-title" style={{ margin: 0 }}>{acc?.name ?? "Música"}</h1>
          {acc?.handle && <small className="muted">{acc.handle}</small>}
        </div>
        <DownloadListPicker />
        <button className="btn" onClick={load}><RefreshCw size={15} /> Actualizar</button>
        <button className="btn danger" onClick={ytmLogout}><LogOut size={15} /> Cerrar sesión</button>
      </div>
      {err && <p className="err">{err}</p>}
      <Tabs id="music" value={tab} onChange={setTab} options={[{ id: "feed", label: "Mi feed" }, { id: "search", label: "Buscar" }, { id: "history", label: "Historial" }, { id: "liked", label: "Me gusta" }, { id: "lists", label: "Listas" }, { id: "stats", label: "Estadísticas" }, ...(hasServer ? [{ id: "server" as const, label: "Mi servidor" }] : [])]} />
      {tab === "server" && <ServerMusic />}
      {tab === "lists" && (open ? (
        <>
          <div className="row" style={{ marginBottom: 12 }}>
            <button className="btn small" onClick={() => setOpen(null)}><ArrowLeft size={14} /> Listas</button>
            <h2 style={{ margin: 0 }}>{open.pl.title}</h2>
          </div>
          {open.songs ? <SongList songs={open.songs} /> : <Spinner />}
        </>
      ) : !lists ? <Spinner /> : lists.length === 0 ? <Empty icon="(・・;)" title="No tiene listas guardadas" /> : (
        <div className="lists-grid">
          {lists.map((pl, i) => (
            <motion.div key={pl.id} className="list-tile" initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: i * 0.03 }} whileHover={{ y: -6 }} onClick={() => openList(pl)}>
              <ListCover pl={pl} />
              <div className="card-title">{pl.title}</div>
              <div className="card-sub">{pl.subtitle}</div>
            </motion.div>
          ))}
        </div>
      ))}
      {tab === "feed" && <Feed />}
      {tab === "search" && <MusicSearch />}
      {tab === "history" && (hist ? <SongList songs={hist} /> : <Spinner />)}
      {tab === "liked" && (likes ? <SongList songs={likes} /> : <Spinner />)}
      {tab === "stats" && (!hist ? <Spinner /> : (
        <>
          <div className="stat-grid">
            <div className="stat"><b>{st.total}</b><span>reproducciones recientes</span></div>
            <div className="stat"><b>{st.topArtists.length ? st.topArtists[0].name : "—"}</b><span>artista más escuchado</span></div>
            <div className="stat"><b>{likes?.length ?? "…"}</b><span>canciones que le gustan</span></div>
          </div>
          <div className="panel">
            <h3>Artistas más escuchados</h3>
            <p className="hint">Según el historial que guarda YouTube Music.</p>
            {st.topArtists.map((a, i) => (
              <div key={a.name} className="artist-bar">
                <img loading="lazy" decoding="async" src={a.thumb} referrerPolicy="no-referrer" alt="" />
                <motion.div className="track" initial={{ width: 0 }} animate={{ width: `${(a.count / st.topArtists[0].count) * 100}%` }} transition={{ delay: i * 0.06, type: "spring", stiffness: 120, damping: 20 }}>
                  {a.name} · {a.count}
                </motion.div>
              </div>
            ))}
          </div>
          <div className="panel">
            <h3>Canciones que más repite</h3>
            <SongList songs={st.topSongs} />
          </div>
        </>
      ))}
    </PageWrap>
  );
}

/** Portada de una lista: la suya o, si YouTube no da ninguna, un mosaico con sus 4 primeras canciones. */
function ListCover({ pl }: { pl: YtPlaylist }) {
  const [thumbs, setThumbs] = useState<string[] | null>(null);
  useEffect(() => {
    if (pl.thumb) return;
    let alive = true;
    playlistSongs(pl.id).then((s) => alive && setThumbs(s.map((x) => x.thumb).filter(Boolean).slice(0, 4) as string[])).catch(() => alive && setThumbs([]));
    return () => { alive = false; };
  }, [pl.id, pl.thumb]);
  if (pl.thumb) return <div className="list-cover single"><img loading="lazy" decoding="async" src={pl.thumb} alt="" referrerPolicy="no-referrer" /></div>;
  if (thumbs && thumbs.length >= 4) return <div className="list-cover">{thumbs.map((t, i) => <img key={i} loading="lazy" decoding="async" src={t} alt="" referrerPolicy="no-referrer" />)}</div>;
  if (thumbs && thumbs.length) return <div className="list-cover single"><img loading="lazy" decoding="async" src={thumbs[0]} alt="" referrerPolicy="no-referrer" /></div>;
  return <div className="list-cover single"><Music2 size={40} /></div>;
}

type JellyCfg = Extract<SourceConfig, { kind: "jellyfin" }>;

/** «Mi servidor»: la música de su Jellyfin (listas, álbumes y búsqueda), en el mismo reproductor. */
function ServerMusic() {
  const servers = settings.use().sources.filter((x): x is JellyCfg => x.kind === "jellyfin");
  const [sid, setSid] = useState(servers[0]?.id);
  const srv = servers.find((x) => x.id === sid) ?? servers[0];
  const [home, setHome] = useState<{ lists: JfTile[]; albums: JfTile[] } | null>(null);
  const [open, setOpen] = useState<{ tile: JfTile; songs: Song[] | null } | null>(null);
  const [q, setQ] = useState("");
  const [found, setFound] = useState<Song[] | "loading" | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    if (!srv) return;
    setHome(null); setErr(""); setOpen(null); setFound(null);
    jfMusicHome(srv).then(setHome).catch((e) => { setErr(errText(e)); setHome({ lists: [], albums: [] }); });
  }, [srv?.id]);
  if (!srv) return null;
  const openTile = (tile: JfTile) => {
    setOpen({ tile, songs: null });
    jfMusicSongs(srv, tile).then((songs) => setOpen({ tile, songs })).catch((e) => { toast(errText(e), "err"); setOpen(null); });
  };
  const find = (e: React.FormEvent) => {
    e.preventDefault();
    if (!q.trim()) { setFound(null); return; }
    setFound("loading");
    jfMusicSearch(srv, q.trim()).then(setFound).catch((x) => { toast(errText(x), "err"); setFound(null); });
  };
  const Tiles = ({ list }: { list: JfTile[] }) => (
    <div className="lists-grid">
      {list.map((t, i) => (
        <motion.div key={t.id} className="list-tile" initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: Math.min(i, 20) * 0.03 }} whileHover={{ y: -6 }} onClick={() => openTile(t)}>
          <div className="list-cover single">{t.thumb ? <img loading="lazy" decoding="async" src={t.thumb} alt="" /> : <Music2 size={40} />}</div>
          <div className="card-title">{t.name}</div>
          <div className="card-sub">{t.sub}</div>
        </motion.div>
      ))}
    </div>
  );
  if (open) return (
    <>
      <div className="row" style={{ marginBottom: 12 }}>
        <button className="btn small" onClick={() => setOpen(null)}><ArrowLeft size={14} /> Mi servidor</button>
        <h2 style={{ margin: 0 }}>{open.tile.name}</h2>
      </div>
      {open.songs ? (open.songs.length ? <SongList songs={open.songs} /> : <Empty icon="(・・;)" title="No tiene canciones" />) : <Spinner />}
    </>
  );
  return (
    <>
      <form className="music-search" onSubmit={find}>
        <div className="row" style={{ gap: 8 }}>
          <input className="input grow" value={q} onChange={(e) => setQ(e.target.value)} placeholder={`Buscar canciones en ${srv.name}…`} />
          <button className="btn primary" type="submit"><SearchIcon size={15} /> Buscar</button>
          {servers.length > 1 && (
            <select className="input" value={srv.id} onChange={(e) => setSid(e.target.value)} style={{ width: "auto" }}>
              {servers.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}
            </select>
          )}
        </div>
      </form>
      {err && <p className="err">{err}</p>}
      {found === "loading" ? <Spinner /> : found ? (found.length ? <SongList songs={found} /> : <Empty icon="(・・;)" title="Sin resultados" />) : !home ? <Spinner /> : (
        <>
          {home.lists.length > 0 && <><div className="row-head"><h2>Listas</h2></div><Tiles list={home.lists} /></>}
          {home.albums.length > 0 && <><div className="row-head"><h2>Álbumes recientes</h2></div><Tiles list={home.albums} /></>}
          {!home.lists.length && !home.albums.length && !err && <Empty icon="♪" title="Su servidor no tiene música" />}
        </>
      )}
    </>
  );
}
