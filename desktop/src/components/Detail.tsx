import { createPortal } from "react-dom";
import { AnimatePresence, motion } from "framer-motion";
import { Check, CheckSquare, Download, Eye, EyeOff, ListChecks, Play, Square, X } from "lucide-react";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { numberIn, scrobble, standardNames, type MediaKind } from "../lib/anilist";
import { AniListScore, AniListStar } from "./Lists";
import { categories, classify, detail as loadDetail, playHeaders, streamUrl, type Detail, type Episode, type Item } from "../lib/catalog";
import { stremioStreams, type StreamChoice } from "../lib/moresources";
import type { PlayRequest } from "../lib/store";
import { fileNameFor, proxied, startDownload, startCbz, startJustSet, type JustSetKind } from "../lib/native";
import { library, settings } from "../lib/store";
import { errText, play, toast, ui } from "../lib/ui";
import { categoryOf, ext, extStore, isAnime, pageRef, type MChapter, type MDetail, type MVideo, type PageRef } from "../mangayomi/runtime";
import { Chibi, CopyButton, DestSwitch, Poster, Spinner, Tabs } from "./common";
import { destLabel } from "../lib/offline";
import { AddToList, FavButton } from "./Lists";
import { extRef, itemRef } from "../lib/lists";
import { nextChapter, setNext } from "../lib/nextup";
import { markWatched, useAniListProgress, watched } from "../lib/watched";

/** Título de la ficha: nombre estándar de AniList (romaji) si lo hay, con el inglés y el de la fuente debajo, y «Copiar nombre». */
function TitleHead({ title, type }: { title: string; type?: MediaKind }) {
  const [names, setNames] = useState<{ romaji: string; english?: string } | null>(null);
  useEffect(() => {
    setNames(null);
    if (!type) return;
    let alive = true;
    standardNames(title, type).then((n) => alive && setNames(n));
    return () => { alive = false; };
  }, [title, type]);
  // Inglés arriba y romaji debajo (si AniList no tiene inglés, solo romaji).
  const main = names?.english || names?.romaji || title;
  const alt = [...new Set([names?.romaji, title].filter((x): x is string => !!x && x.toLowerCase() !== main.toLowerCase()))];
  return (
    <>
      <h1 className="title-head">{main} <CopyButton text={main} /></h1>
      {alt.length > 0 && <div className="alt-names">{alt.map((a) => <span key={a}>{a} <CopyButton text={a} size={12} /></span>)}</div>}
    </>
  );
}

export function Sheet({ children, backdrop, onClose }: { children: ReactNode; backdrop?: string; onClose: () => void }) {
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  }, [onClose]);
  return (
    <motion.div className="overlay" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
      <motion.div
        className="sheet"
        initial={{ y: 60, scale: 0.96, opacity: 0 }}
        animate={{ y: 0, scale: 1, opacity: 1 }}
        exit={{ y: 40, scale: 0.97, opacity: 0 }}
        transition={{ type: "spring", stiffness: 280, damping: 30 }}
        onClick={(e) => e.stopPropagation()}
      >
        <button className="icon-btn sheet-close" onClick={onClose}><X size={18} /></button>
        <div className="sheet-hero">
          {backdrop && <img loading="lazy" decoding="async" src={backdrop} alt="" referrerPolicy="no-referrer" />}
          <div className="veil" />
        </div>
        {children}
      </motion.div>
    </motion.div>
  );
}

const close = () => ui.set({ overlay: null });

/** Ficha de algo de Xtream / M3U. */
export function ItemDetail({ item }: { item: Item }) {
  const s = settings.use();
  const lib = library.use();
  const seenKeys = watched.use().keys;
  const src = s.sources.find((x) => x.id === item.sourceId);
  const [d, setD] = useState<Detail | null>(null);
  const [err, setErr] = useState("");
  const [season, setSeason] = useState<string>("");
  const [isHentaiCat, setIsHentaiCat] = useState(false);
  const [isAnimeCat, setIsAnimeCat] = useState(false);
  const [isAdultCat, setIsAdultCat] = useState(false);
  const [resolving, setResolving] = useState(false);
  const [choices, setChoices] = useState<{ req: PlayRequest; list: StreamChoice[] } | null>(null);

  useEffect(() => {
    if (!src) return;
    loadDetail(src, item)
      .then((x) => {
        setD(x);
        const first = Object.keys(x.seasons ?? {})[0];
        if (first) setSeason(first);
      })
      .catch((e) => setErr(errText(e)));
    categories(src, item.kind).then((cats) => {
      const c = cats.find((c) => c.id === item.categoryId);
      if (c) {
        const sec = classify(c, s.overrides);
        setIsAnimeCat(["anime", "hentai"].includes(sec));
        setIsHentaiCat(sec === "hentai");
        setIsAdultCat(sec === "hentai" || sec === "jav");
      }
    });
  }, [item.id]);

  if (!src) return null;
  const episodes: Episode[] = d?.seasons?.[Number(season)] ?? [];

  const launch = async (p: PlayRequest) => {
    if (!p.url.startsWith("stremio://")) {
      play({ ...p, headers: p.headers ?? playHeaders(src) });
      close();
      return;
    }
    setResolving(true);
    try {
      const list = await stremioStreams(s.sources, p.url);
      if (!list.length) throw new Error("Ningún add-on de Stremio devolvió un stream reproducible. Añada uno de streams (p. ej. con TorBox o Put.io).");
      if (list.length === 1) { play({ ...p, url: list[0].url, headers: list[0].headers }); close(); }
      else setChoices({ req: p, list });
    } catch (x) {
      toast(errText(x), "err");
    } finally {
      setResolving(false);
    }
  };
  const playMain = () => launch({ url: streamUrl(src, item), title: item.name, poster: item.poster, key: `${item.sourceId}:${item.kind}:${item.id}`, live: item.kind === "live", from: { item } });
  /** Petición de un episodio; deja apuntado el siguiente (temporada tras temporada) para el reproductor. */
  const epReq = (e: Episode): PlayRequest => {
    const r: PlayRequest = {
      url: e.url,
      title: item.name,
      subtitle: `T${e.season} · E${e.number} — ${e.title}`,
      poster: item.poster,
      key: `${item.sourceId}:ep:${e.id}`,
      anime: isAnimeCat ? { series: item.name, episode: e.number } : undefined,
      from: { item },
    };
    const all = Object.keys(d?.seasons ?? {}).map(Number).sort((a, b) => a - b).flatMap((k) => d?.seasons?.[k] ?? []);
    const i = all.findIndex((x) => x.id === e.id);
    const following = i >= 0 ? all[i + 1] : undefined;
    setNext(r.key, following && {
      label: `T${following.season} · E${following.number}`,
      load: async () => {
        const n = epReq(following);
        if (!n.url.startsWith("stremio://")) return { ...n, headers: n.headers ?? playHeaders(src) };
        const list = await stremioStreams(s.sources, n.url);   // Stremio: el primer stream que den sus add-ons
        return list.length ? { ...n, url: list[0].url, headers: list[0].headers } : null;
      },
    });
    return r;
  };
  const playEp = (e: Episode) => launch(epReq(e));
  const dl = async (url: string, name: string, sub: string) => {
    try {
      await startDownload({ url, title: name, fileName: fileNameFor(name, url), poster: item.poster, subfolder: sub });
      toast(`Descargando ${name}`, "ok");
    } catch (e) {
      toast(errText(e), "err");
    }
  };
  const folder = isAnimeCat ? "Anime" : item.kind === "series" ? "Series" : "Películas";
  const meta = { name: item.name, imageUrl: item.poster, description: d?.plot, genre: (d?.genre ?? "").split(",").map((g) => g.trim()).filter(Boolean) };
  /** Con el formato de JustSet: anime/H, series por temporada, películas y JAV. */
  const dlJS = (url: string, kind: JustSetKind, episode?: string) => {
    try {
      startJustSet({ url, kind, episode, poster: item.poster, meta }).then(() => toast(`Descargando ${item.name}${episode ? ` · ${episode}` : ""}`, "ok")).catch((x) => toast(errText(x), "err"));
    } catch (x) { toast(errText(x), "err"); }
  };
  const dlEp = (e: Episode) => dlJS(e.url, isAnimeCat ? { anime: { series: item.name, adult: isHentaiCat, season: e.season } } : { series: { series: item.name, season: e.season } }, `Episodio ${e.number}`);
  const saved = itemRef(item, isAdultCat);

  return (
    <Sheet backdrop={d?.backdrop || item.poster} onClose={close}>
      <div className="sheet-body">
        <div><Poster src={item.poster} title={item.name} /></div>
        <div>
          <TitleHead title={item.name} type={isAnimeCat ? "ANIME" : undefined} />
          <div className="meta">
            {d?.year && <span>{String(d.year).slice(0, 4)}</span>}
            {d?.genre && <span>{d.genre}</span>}
            {item.rating && <span>★ {item.rating}</span>}
            <span>{item.kind === "live" ? "En directo" : item.kind === "movie" ? "Película" : "Serie"}</span>
          </div>
          {d?.plot && <p className="plot">{d.plot}</p>}
          {err && <p className="err">{err}</p>}
          <div className="row" style={{ marginBottom: 20 }}>
            {item.kind !== "series" && <button className="btn primary" onClick={playMain}><Play size={16} fill="currentColor" /> Reproducir</button>}
            {item.kind === "movie" && src.kind !== "stremio" && src.kind !== "jellyfin" && <button className="btn" onClick={() => dlJS(streamUrl(src, item), isAdultCat && !isHentaiCat ? { jav: item.name } : { movie: item.name })}><Download size={16} /> Descargar</button>}
            {item.kind === "series" && episodes.length > 0 && (
              <>
                <button className="btn primary" onClick={() => playEp(episodes[0])}><Play size={16} fill="currentColor" /> Empezar</button>
                <button className="btn" onClick={() => episodes.forEach((e) => dlEp(e))}>
                  <Download size={16} /> Descargar temporada
                </button>
              </>
            )}
            <FavButton r={saved} />
            <AddToList r={saved} />
            {isAnimeCat && <AniListScore title={item.name} type="ANIME" />}
            {isAnimeCat && <AniListStar title={item.name} type="ANIME" />}
          </div>
          {(item.kind === "series" ? episodes.length > 0 : item.kind === "movie" && src.kind !== "stremio" && src.kind !== "jellyfin") && <div style={{ margin: "-8px 0 16px" }}><DestSwitch /></div>}
          {item.kind === "series" && !d && !err && <Spinner />}
          {d?.seasons && Object.keys(d.seasons).length > 0 && (
            <>
              {Object.keys(d.seasons).length > 1 && (
                <Tabs id="seasons" value={season} onChange={setSeason} options={Object.keys(d.seasons).map((k) => ({ id: k, label: `Temporada ${k}` }))} />
              )}
              <div className="episodes">
                {episodes.map((e, i) => {
                  const h = lib.history.find((x) => x.key === `${item.sourceId}:ep:${e.id}`);
                  const done = !!seenKeys[`${item.sourceId}:ep:${e.id}`] || (!!h && h.position / h.duration > 0.85);
                  return (
                    <motion.div key={e.id} className="episode" initial={{ opacity: 0, x: -10 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: Math.min(i, 20) * 0.02 }} onClick={() => playEp(e)}>
                      <div className="num">{done ? <Check size={15} /> : e.number}</div>
                      <div className="t">
                        <div>{e.title}</div>
                        {done ? <small>Visto</small> : h && <small>{Math.round((h.position / h.duration) * 100)}% visto</small>}
                      </div>
                      <button className="icon-btn" title="Descargar" onClick={(ev) => { ev.stopPropagation(); dlEp(e); }}>
                        <Download size={15} />
                      </button>
                    </motion.div>
                  );
                })}
              </div>
            </>
          )}
        </div>
      </div>
      {resolving && <div className="overlay" style={{ alignItems: "center" }}><Spinner label="Buscando streams…" /></div>}
      <AnimatePresence>
        {choices && (
          <motion.div className="overlay" style={{ alignItems: "center" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={() => setChoices(null)}>
            <motion.div className="panel" style={{ width: 560, maxHeight: "80vh", overflow: "auto", background: "var(--bg2)" }} initial={{ scale: 0.94 }} animate={{ scale: 1 }} onClick={(x) => x.stopPropagation()}>
              <h3>Elija stream</h3>
              <div className="episodes">
                {choices.list.slice(0, 40).map((c, i) => (
                  <div key={i} className="episode" onClick={() => { play({ ...choices.req, url: c.url, headers: c.headers }); setChoices(null); close(); }}>
                    <div className="num"><Play size={14} /></div>
                    <div className="t"><div style={{ fontSize: 13 }}>{c.title}</div></div>
                  </div>
                ))}
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </Sheet>
  );
}

const STATUS = ["En emisión", "Completo", "En pausa", "Cancelado", "Terminado", ""];
const epNumber = (name: string, i: number, total: number) => {
  const m = name.match(/(?:ep(?:isod(?:e|io))?|cap(?:[ií]tulo)?|#)\s*\.?\s*(\d+(?:\.\d+)?)/i) || name.match(/(\d+(?:\.\d+)?)(?!.*\d)/);
  return m ? Math.floor(Number(m[1])) : total - i;
};

/** Ficha de algo de una extensión de Mangayomi. */
export function ExtDetail({ extId, link, name, imageUrl }: { extId: string; link: string; name: string; imageUrl?: string }) {
  const e = extStore.use().installed[extId];
  const [d, setD] = useState<MDetail | null>(null);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [videos, setVideos] = useState<{ ch: MChapter; list: MVideo[] } | null>(null);
  const [picking, setPicking] = useState<Set<string> | null>(null);
  const [batch, setBatch] = useState<{ done: number; total: number } | null>(null);
  const anime = e ? isAnime(e) : true;
  const seen = watched.use().keys;

  useEffect(() => {
    ext.detail(extId, link).then(setD).catch((x) => setErr(errText(x)));
  }, [link]);

  const chapters = useMemo(() => d?.episodes ?? d?.chapters ?? [], [d]);
  const title = d?.title || d?.name || name;
  const aniProgress = useAniListProgress(d && e && categoryOf(e) !== "jav" ? title : undefined, anime ? "ANIME" : "MANGA");
  const epKey = (ch: MChapter) => `ext:${extId}:${ch.url}`;
  const isSeen = (ch: MChapter, i: number) => !!seen[epKey(ch)] || (aniProgress > 0 && epNumber(ch.name, i, chapters.length) <= aniProgress);
  const saved = extRef(extId, link, title, imageUrl || d?.imageUrl, !!e?.isNsfw);

  const open = async (ch: MChapter) => {
    if (!anime) {
      const i = chapters.indexOf(ch);
      ui.set({ overlay: { kind: "reader", extId, url: ch.url, title: `${title} — ${ch.name}`, series: title, chapter: numberIn(ch.name) || chapters.length - i } });
      return;
    }
    setBusy(ch.url);
    try {
      const list = await ext.videos(extId, ch.url);
      if (!list?.length) throw new Error("La extensión no devolvió vídeos para este episodio.");
      setVideos({ ch, list });
    } catch (x) {
      toast(errText(x), "err");
    } finally {
      setBusy(null);
    }
  };

  /** Petición de un episodio; su siguiente resuelve el vídeo cuando haga falta, con la misma calidad si la hay. */
  const extReq = (v: MVideo, ch: MChapter): PlayRequest => {
    const i = chapters.indexOf(ch);
    const r: PlayRequest = {
      url: v.url,
      headers: v.headers,
      title,
      subtitle: `${ch.name} · ${v.quality}`,
      poster: imageUrl || d?.imageUrl,
      key: `ext:${extId}:${ch.url}`,
      anime: e && categoryOf(e) === "jav" ? undefined : { series: title, episode: epNumber(ch.name, i, chapters.length), adult: !!e && (categoryOf(e) === "hentai" || !!e.isNsfw), label: ch.name },
      from: { ext: { extId, link, name: title, imageUrl: imageUrl || d?.imageUrl } },
    };
    const following = nextChapter(chapters, ch, numberIn);
    setNext(r.key, following && {
      label: following.name,
      load: async () => {
        const list = await ext.videos(extId, following.url);
        const v2 = list?.find((x) => x.quality === v.quality) ?? list?.[0];
        return v2 ? extReq(v2, following) : null;
      },
    });
    return r;
  };
  const playVideo = (v: MVideo, ch: MChapter) => {
    play(extReq(v, ch));
    ui.set({ overlay: null });
  };
  /** Capítulo de manga → .cbz en su carpeta de importación (para JustSet). */
  const dlChapter = async (ch: MChapter) => {
    if (!e) return;
    setBusy(ch.url);
    try {
      const pages = (await ext.resolvedPages(extId, ch.url)).map((p) => ({ url: p.url, headers: p.headers }));
      const img = d?.imageUrl || imageUrl;
      await startCbz({
        source: e.name, adult: !!e.isNsfw || categoryOf(e) !== "anime", title, chapter: ch.name, pages, poster: imageUrl,
        meta: { name: title, imageUrl: img && !img.includes("127.0.0.1") ? img : undefined, description: d?.description, genre: d?.genre ?? [], imageReferer: e.baseUrl },
      });
      toast(`Descargando ${title} · ${ch.name} ${destLabel(settings.get().downloadDest ?? "server")}`, "ok");
    } catch (x) {
      toast(errText(x), "err");
    } finally {
      setBusy(null);
    }
  };
  const dlVideo = async (v: MVideo, ch: MChapter, quiet = false) => {
    try {
      const nm = `${title} - ${ch.name}`;
      let url = v.url;
      // HLS (.m3u8): la app baja los trozos y los une; va directo, con el Referer de la fuente.
      // La app reconoce el HLS por su contenido (aunque la URL no diga .m3u8), así que solo pasa por el
      // proxy local un MP4 que necesite cabeceras raras (cookies, Origin); el Referer lo manda la descarga.
      const hls = /\.m3u8|\/m3u8\/|mpegurl|hls/i.test(url + " " + (v.quality || ""));
      const extra = Object.keys(v.headers ?? {}).filter((k) => !/^(referer|user-agent)$/i.test(k));
      if (!hls && extra.length) url = await proxied(url, v.headers!);
      const img = imageUrl || d?.imageUrl;
      const jav = !!e && categoryOf(e) === "jav";
      await startJustSet({
        url, poster: img, episode: ch.name, headers: hls || !extra.length ? v.headers : undefined, source: e?.name,
        kind: jav ? { jav: title } : { anime: { series: title, adult: !!e && (categoryOf(e) === "hentai" || !!e.isNsfw) } },
        meta: { name: title, imageUrl: img && !img.includes("127.0.0.1") ? img : d?.imageUrl, description: d?.description, genre: d?.genre ?? [], imageReferer: e?.baseUrl },
      });
      if (!quiet) toast(`Descargando ${nm} ${destLabel(settings.get().downloadDest ?? "server")}`, "ok");
    } catch (x) {
      if (quiet) throw x;
      toast(errText(x), "err");
    }
  };

  /** Episodio sin elegir calidad: usa el primer vídeo directo (HLS o MP4) y, si no hay, el primero. */
  const dlAuto = async (ch: MChapter, quiet = false) => {
    if (!anime) return dlChapter(ch);
    const list = await ext.videos(extId, ch.url);
    if (!list?.length) throw new Error(`${ch.name}: la extensión no dio vídeos`);
    const v = list.find((x) => /\.m3u8|\/m3u8\/|\.mp4/i.test(x.url)) ?? list[0];
    await dlVideo(v, ch, quiet);
  };
  const dlMany = async (list: MChapter[]) => {
    if (!list.length) return;
    setPicking(null);
    setBatch({ done: 0, total: list.length });
    let fails = 0;
    // Del más antiguo al más nuevo, de uno en uno (la cola de descargas los baja en orden).
    for (const [k, ch] of [...list].reverse().entries()) {
      try { await dlAuto(ch, true); } catch (x) { fails++; toast(errText(x), "err"); }
      setBatch({ done: k + 1, total: list.length });
    }
    setBatch(null);
    toast(fails ? `En cola ${list.length - fails} de ${list.length}; ${fails} fallaron` : `${list.length} ${anime ? "episodios" : "capítulos"} en la cola de descargas`, fails ? "err" : "ok");
  };
  const togglePick = (ch: MChapter) => setPicking((p) => {
    const n = new Set(p ?? []);
    n.has(ch.url) ? n.delete(ch.url) : n.add(ch.url);
    return n;
  });

  return (
    <Sheet backdrop={imageUrl || d?.imageUrl} onClose={close}>
      <div className="sheet-body">
        <div><Poster src={imageUrl || d?.imageUrl} title={title} /></div>
        <div>
          <TitleHead title={title} type={e && categoryOf(e) !== "jav" ? (anime ? "ANIME" : "MANGA") : undefined} />
          <div className="meta">
            {e && <span>{e.name}</span>}
            {d?.status != null && STATUS[d.status] && <span>{STATUS[d.status]}</span>}
            {d?.author && <span>{d.author}</span>}
            {d?.genre?.slice(0, 4).map((g) => <span key={g}>{g}</span>)}
          </div>
          {d?.description && <p className="plot">{d.description}</p>}
          <div className="row" style={{ marginBottom: 16 }}>
            <FavButton r={saved} />
            <AddToList r={saved} />
            {e && categoryOf(e) !== "jav" && <AniListScore title={title} type={anime ? "ANIME" : "MANGA"} />}
            {e && categoryOf(e) !== "jav" && <AniListStar title={title} type={anime ? "ANIME" : "MANGA"} />}
          </div>
          {err && <p className="err">{err}</p>}
          {!d && !err && <Spinner label="Preguntando a la extensión…" />}
          {chapters.length > 0 && (
            <div className="row ep-tools">
              <DestSwitch />
              {picking ? (
                <>
                  <button className="btn small primary" disabled={!picking.size || !!batch} onClick={() => dlMany(chapters.filter((c) => picking.has(c.url)))}><Download size={14} /> Descargar {picking.size || ""}</button>
                  <button className="btn small" onClick={() => setPicking(new Set(picking.size === chapters.length ? [] : chapters.map((c) => c.url)))}><CheckSquare size={14} /> {picking.size === chapters.length ? "Ninguno" : "Todos"}</button>
                  <button className="btn small" onClick={() => setPicking(new Set(chapters.filter((c, i) => !isSeen(c, i)).map((c) => c.url)))}><EyeOff size={14} /> Sin ver</button>
                  <button className="btn small" onClick={() => setPicking(null)}><X size={14} /> Cancelar</button>
                </>
              ) : (
                <>
                  <button className="btn small" disabled={!!batch} onClick={() => dlMany(chapters)}><Download size={14} /> Descargar todo</button>
                  <button className="btn small" disabled={!!batch} onClick={() => setPicking(new Set())}><ListChecks size={14} /> Elegir {anime ? "episodios" : "capítulos"}</button>
                </>
              )}
              {batch && <span className="muted" style={{ fontSize: 13 }}>Preparando {batch.done} de {batch.total}…</span>}
              {aniProgress > 0 && <span className="muted" style={{ fontSize: 13, marginLeft: "auto" }}>AniList: {anime ? "episodio" : "capítulo"} {aniProgress}</span>}
            </div>
          )}
          <div className="episodes">
            {chapters.map((ch, i) => {
              const done = isSeen(ch, i);
              const picked = picking?.has(ch.url);
              return (
                <motion.div key={ch.url + i} className={`episode ${done ? "seen" : ""} ${picked ? "picked" : ""}`} initial={{ opacity: 0, x: -10 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: Math.min(i, 20) * 0.02 }} onClick={() => (picking ? togglePick(ch) : open(ch))}>
                  <div className="num">{picking ? (picked ? <CheckSquare size={16} /> : <Square size={16} />) : busy === ch.url ? <div className="spinner" style={{ width: 18, height: 18, borderWidth: 2 }} /> : done ? <Check size={15} /> : anime ? <Play size={14} /> : chapters.length - i}</div>
                  <div className="t">
                    <div>{ch.name}</div>
                    {(ch.scanlator || done) && <small>{[done && "Visto", ch.scanlator].filter(Boolean).join(" · ")}</small>}
                  </div>
                  {!picking && (
                    <>
                      <button className="icon-btn" title={done ? "Marcar como no visto" : "Marcar como visto"} onClick={(x) => { x.stopPropagation(); markWatched(epKey(ch), !seen[epKey(ch)] && !done); }}>{done ? <EyeOff size={15} /> : <Eye size={15} />}</button>
                      <button className="icon-btn" title="Descargar" onClick={(x) => { x.stopPropagation(); dlAuto(ch).then(() => {}, (err) => toast(errText(err), "err")); }}><Download size={15} /></button>
                    </>
                  )}
                </motion.div>
              );
            })}
          </div>
        </div>
      </div>
      {createPortal(<AnimatePresence>
        {videos && (
          <motion.div className="overlay" style={{ alignItems: "center" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={() => setVideos(null)}>
            <motion.div className="panel" style={{ width: 460, background: "var(--bg2)" }} initial={{ scale: 0.94 }} animate={{ scale: 1 }} onClick={(x) => x.stopPropagation()}>
              <h3>Elija calidad</h3>
              <p className="hint">{videos.ch.name}</p>
              <div className="episodes">
                {videos.list.map((v, i) => (
                  <div key={i} className="episode" onClick={() => playVideo(v, videos.ch)}>
                    <div className="num"><Play size={14} /></div>
                    <div className="t"><div>{v.quality}</div></div>
                    <button className="icon-btn" onClick={(x) => { x.stopPropagation(); dlVideo(v, videos.ch); }} title="Descargar"><Download size={15} /></button>
                  </div>
                ))}
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>, document.body)}
    </Sheet>
  );
}

/** Lector de manga sencillo (vertical). */
/** Página del lector. Si la fuente solo dio la página HTML (lazy), pide su imagen cuando está cerca de verse,
 *  así al abrir un capítulo no se descarga todo de golpe. */
function ReaderPage({ extId, page }: { extId: string; page: PageRef }) {
  const box = useRef<HTMLDivElement>(null);
  const [src, setSrc] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let off = false;
    const show = async (p: PageRef) => {
      const u = p.headers && Object.keys(p.headers).length ? await proxied(p.url, p.headers) : p.url;
      if (!off) setSrc(u);
    };
    if (!page.lazy) { show(page); return () => { off = true; }; }
    const el = box.current;
    if (!el) return;
    const io = new IntersectionObserver((es) => {
      if (!es.some((x) => x.isIntersecting)) return;
      io.disconnect();
      ext.image(extId, page).then(show).catch(() => { if (!off) setFailed(true); });
    }, { rootMargin: "1200px 0px" });
    io.observe(el);
    return () => { off = true; io.disconnect(); };
  }, [extId, page.url]);
  if (src) return <img src={src} loading="lazy" referrerPolicy="no-referrer" alt="" />;
  return <div ref={box} className="empty" style={{ minHeight: "70vh", width: "min(900px, 100%)" }}>{failed ? "No se pudo cargar esta página" : <Spinner />}</div>;
}

export function Reader({ extId, url, title, series, chapter }: { extId: string; url: string; title: string; series?: string; chapter?: number }) {
  const marked = useRef(false);
  const onScroll = (e: React.UIEvent<HTMLDivElement>) => {
    const el = e.currentTarget;
    if (marked.current || !series || !chapter || !pages?.length) return;
    if (el.scrollTop + el.clientHeight >= el.scrollHeight * 0.9) {
      marked.current = true;
      scrobble(series, chapter, "MANGA").then((m) => m && toast(m, "ok")).catch((x) => toast(errText(x), "err"));
    }
  };
  const [pages, setPages] = useState<PageRef[] | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    ext
      .pages(extId, url)
      .then((list) => setPages(list.map(pageRef)))
      .catch((e) => setErr(errText(e)));
  }, [url]);
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === "Escape" && ui.set({ overlay: null });
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  }, []);
  return (
    <motion.div className="player" onScroll={onScroll} style={{ overflowY: "auto", display: "block", background: "#08080c" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
      <div className="player-top" style={{ position: "fixed" }}>
        <button className="icon-btn" onClick={() => ui.set({ overlay: null })}><X size={18} /></button>
        <div className="t"><b>{title}</b>{pages && <small>{pages.length} páginas</small>}</div>
      </div>
      {err && <div className="empty err"><Chibi mood="crossed" size={84} />{err}</div>}
      {!pages && !err && <Spinner label="Cargando páginas…" />}
      <div className="reader">
        {pages?.map((p, i) => <ReaderPage key={i} extId={extId} page={p} />)}
      </div>
    </motion.div>
  );
}
