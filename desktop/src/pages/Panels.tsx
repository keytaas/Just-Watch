import { altNames } from "../lib/anilist";
import { AnimatePresence, motion } from "framer-motion";
import { Search, Sparkles } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { Card, Chips, Empty, PageWrap, Spinner, Shelf } from "../components/common";
import { categories, classify, items, SECTIONS, type Category, type Item, type Kind, type SectionId } from "../lib/catalog";
import { proxiedSync, proxyPort } from "../lib/native";
import { settings } from "../lib/store";
import { errText, go, toast, ui } from "../lib/ui";
import { search as ytSearch, ytm, ytmPlay, type Song } from "../lib/ytmusic";
import { categoryOf, ext, extStore, type Installed, type MItem } from "../mangayomi/runtime";
import { ExtSourceRow, HLock, loadItems, openItem } from "./Catalog";

export type PanelId = "video" | "anime" | "manga" | "jav" | "hentai" | "hmanga";

export const PANELS: Record<PanelId, { title: string; subtitle: string; sections: SectionId[]; exts: ("anime" | "hentai" | "jav" | "manga")[]; colors: [string, string] }> = {
  video: { title: "Películas y TV", subtitle: "Películas, series y canales", sections: ["movies", "series", "live", "other"], exts: [], colors: ["#f2404d", "#8c1a59"] },
  anime: { title: "Anime", subtitle: "Series y películas de anime", sections: ["anime"], exts: ["anime"], colors: ["#618cff", "#9e59ff"] },
  manga: { title: "Manga", subtitle: "Manga, manhwa y webtoon", sections: ["manga"], exts: ["manga"], colors: ["#ff9e40", "#ff5959"] },
  jav: { title: "JAV", subtitle: "Películas JAV en español", sections: ["jav"], exts: ["jav"], colors: ["#f23359", "#7326b3"] },
  hentai: { title: "Hentai", subtitle: "Anime +18", sections: ["hentai"], exts: ["hentai"], colors: ["#ff4d80", "#d926bf"] },
  hmanga: { title: "Hentai manga", subtitle: "Manga y doujin +18", sections: [], exts: ["manga"], colors: ["#ff4d80", "#d926bf"] },
};

/** Tres grupos, cada uno con su mitad normal y su mitad +18. */
const GROUPS: { normal: PanelId; adult: PanelId }[] = [
  { normal: "video", adult: "jav" },
  { normal: "anime", adult: "hentai" },
  { normal: "manga", adult: "hmanga" },
];

/** Explorar: Películas y TV / Anime / Manga arriba y un interruptor +18 que cambia cada uno a JAV / Hentai / Hentai manga. */
export function ExplorePage() {
  const s = settings.use();
  const [group, setGroup] = useState(() => Math.min(2, Math.max(0, Number(localStorage.getItem("jw.explore.g") ?? 0) || 0)));
  const [adultOn, setAdultOn] = useState(() => localStorage.getItem("jw.explore.adult") === "1");
  const adult = adultOn && s.showH;
  const choose = (g: number) => { setGroup(g); localStorage.setItem("jw.explore.g", String(g)); };
  const toggle = () => { setAdultOn(!adultOn); localStorage.setItem("jw.explore.adult", adultOn ? "0" : "1"); };
  const current = adult ? GROUPS[group].adult : GROUPS[group].normal;
  return (
    <>
      <div className="explore-bar">
        {GROUPS.map((g, i) => {
          const id = adult ? g.adult : g.normal;
          const on = i === group;
          const colors = PANELS[id].colors;
          return (
            <motion.button key={i} className={`explore-chip ${on ? "on" : ""}`} whileTap={{ scale: 0.94 }} onClick={() => choose(i)}>
              {on && <motion.span layoutId="explore-pill" className="explore-pill" style={{ background: `linear-gradient(135deg, ${colors[0]}, ${colors[1]})` }} transition={{ type: "spring", stiffness: 420, damping: 34 }} />}
              <span style={{ position: "relative" }}>{PANELS[id].title}</span>
            </motion.button>
          );
        })}
        {s.showH && (
          <motion.button className={`explore-chip ${adult ? "on" : ""}`} style={{ marginLeft: "auto", ...(adult ? { background: "linear-gradient(135deg, #ff4d80, #d926bf)", color: "white" } : {}) }} whileTap={{ scale: 0.94 }} onClick={toggle} title="Cambiar a la mitad +18">
            +18
          </motion.button>
        )}
      </div>
      <PanelPage key={current} panel={current} />
    </>
  );
}

const ADULT: SectionId[] = ["hentai", "jav"];

/** Busca títulos en sus servidores dentro de los apartados pedidos. */
async function searchServers(q: string, sections: SectionId[] | "all"): Promise<Item[]> {
  const s = settings.get();
  const n = q.toLowerCase();
  const kinds: Kind[] = ["movie", "series", "live"];
  const out: Item[] = [];
  await Promise.allSettled(s.sources.flatMap((src) => kinds.map(async (k) => {
    const cats = await categories(src, k);
    const wanted = cats.filter((c) => sections === "all" ? (s.showH || !ADULT.includes(classify(c, s.overrides))) : sections.includes(classify(c, s.overrides)));
    if (!wanted.length) return;
    const all = src.kind === "xtream" || src.kind === "m3u" ? await items(src, k) : (await Promise.all(wanted.slice(0, 10).map((c) => items(src, k, c.id).catch(() => [])))).flat();
    const ok = new Set(wanted.map((c) => c.id));
    out.push(...all.filter((i) => i.name.toLowerCase().includes(n) && (!i.categoryId || ok.has(i.categoryId))));
  })));
  // La misma obra puede estar en varias bibliotecas o listas: una sola vez.
  const seen = new Set<string>();
  return out.filter((i) => { const k = `${i.sourceId}:${i.id}`; if (seen.has(k)) return false; seen.add(k); return true; }).slice(0, 200);
}

/** Qué apartados tienen categorías en sus servidores (para no mostrar chips vacíos). */
function useAnyCats(sections: SectionId[]) {
  const s = settings.use();
  const [cats, setCats] = useState<SectionId[]>([]);
  useEffect(() => {
    let alive = true;
    Promise.allSettled(s.sources.flatMap((src) => (["movie", "series", "live"] as Kind[]).map((k) => categories(src, k)))).then((res) => {
      if (!alive) return;
      const found = new Set(res.flatMap((r) => (r.status === "fulfilled" ? r.value : [])).map((c) => classify(c, s.overrides)));
      setCats(sections.filter((x) => found.has(x)));
    });
    return () => { alive = false; };
  }, [s.sources, sections.join()]);
  return { cats };
}

function useExtImg(e: Installed) {
  const [img, setImg] = useState<(u?: string) => string | undefined>(() => (u?: string) => u);
  useEffect(() => {
    Promise.all([ext.imageHeaders(String(e.id)), proxyPort()]).then(([h, port]) => { if (h) setImg(() => (u?: string) => (u ? proxiedSync(port, u, h) : u)); });
  }, [e.id]);
  return img;
}

function ExtResults({ e, q, alts = [] }: { e: Installed; q: string; alts?: string[] }) {
  const [list, setList] = useState<MItem[] | null>(null);
  const img = useExtImg(e);
  const altKey = alts.join("|");
  useEffect(() => {
    setList(null);
    let alive = true;
    // Busca con lo escrito y con su otro nombre (inglés / romaji), sin repetir resultados.
    const one = (t: string) => ext.search(String(e.id), t, 1).then((r) => r.list).catch(() => [] as MItem[]);
    Promise.all([q, ...alts].map(one)).then((all) => {
      if (!alive) return;
      const seen = new Set<string>();
      setList(all.flat().filter((it) => !seen.has(it.link) && !!seen.add(it.link)).slice(0, 30));
    });
    return () => { alive = false; };
  }, [e.id, q, altKey]);
  if (list && list.length === 0) return null;
  return (
    <>
      <div className="row-head"><h2>{e.name}</h2></div>
      {!list ? <Spinner /> : (
        <Shelf className="hscroll">
          {list.map((it, i) => <Card key={it.link + i} index={i} title={it.name} src={img(it.imageUrl)} onClick={() => ui.set({ overlay: { kind: "ext", extId: String(e.id), link: it.link, name: it.name, imageUrl: img(it.imageUrl) } })} />)}
        </Shelf>
      )}
    </>
  );
}

/** Resultados para un panel o para el buscador global. */
export function SearchResults({ q, sections, extCats, music }: { q: string; sections: SectionId[] | "all"; extCats: ("anime" | "hentai" | "jav" | "manga")[]; music?: boolean }) {
  const s = settings.use();
  const unlocked = ui.use().hUnlocked;
  const { loggedIn } = ytm.use();
  const adultOk = s.showH && (!s.hPin || unlocked);
  const installed = extStore.use().installed;
  const exts = Object.values(installed).filter((e) => {
    const c = categoryOf(e);
    if (!extCats.includes(c)) return false;
    return c === "anime" || c === "manga" ? (adultOk || !e.isNsfw) : adultOk;
  });
  const [media, setMedia] = useState<Item[] | null>(null);
  const [songs, setSongs] = useState<Song[] | null>(null);
  const [alts, setAlts] = useState<string[] | null>(null);
  const animeLike = extCats.some((c) => c === "anime" || c === "hentai" || c === "manga");
  useEffect(() => {
    setAlts(null);
    if (!animeLike) { setAlts([]); return; }
    let alive = true;
    altNames(q).then((a) => alive && setAlts(a.slice(0, 2)));
    return () => { alive = false; };
  }, [q]);
  useEffect(() => {
    if (alts === null) return;
    setMedia(null);
    const secs = sections === "all" ? "all" : sections.filter((x) => adultOk || !ADULT.includes(x));
    Promise.all([q, ...alts].map((t) => searchServers(t, secs).catch(() => [] as Item[]))).then((all) => {
      const seen = new Set<string>();
      setMedia(all.flat().filter((i) => { const k = `${i.sourceId}:${i.kind}:${i.id}`; return !seen.has(k) && !!seen.add(k); }));
    });
    if (music && loggedIn) ytSearch(q).then(setSongs).catch(() => setSongs([]));
  }, [q, adultOk, alts]);
  return (
    <>
      {s.sources.length > 0 && (
        <>
          <div className="row-head"><h2>De sus servidores {media && <small className="muted">· {media.length}</small>}</h2></div>
          {!media ? <Spinner /> : media.length === 0 ? <p className="muted">Nada en sus servidores.</p> : (
            <div className="grid">
              {media.map((i, idx) => <Card key={`${i.sourceId}:${i.kind}:${i.id}`} index={idx} title={i.name} src={i.poster} shape={i.kind === "live" ? "wide" : "tall"} onClick={() => openItem(i)} />)}
            </div>
          )}
        </>
      )}
      {alts !== null && exts.map((e) => <ExtResults key={e.id} e={e} q={q} alts={categoryOf(e) === "jav" ? [] : alts} />)}
      {music && songs && songs.length > 0 && (
        <>
          <div className="row-head"><h2>Música</h2></div>
          {songs.slice(0, 12).map((x) => (
            <div key={x.videoId} className="song" onClick={() => ytmPlay(x.videoId).catch((e) => toast(errText(e), "err"))}>
              <img loading="lazy" decoding="async" src={x.thumb} alt="" referrerPolicy="no-referrer" />
              <div style={{ minWidth: 0 }}><b>{x.title}</b><small>{x.artist}</small></div>
            </div>
          ))}
        </>
      )}
    </>
  );
}

function SearchBox({ value, onChange, placeholder, autoFocus }: { value: string; onChange: (v: string) => void; placeholder: string; autoFocus?: boolean }) {
  return (
    <div className="toolbar">
      <div className="search" style={{ flex: 1, maxWidth: 560 }}>
        <Search size={16} className="muted" />
        <input autoFocus={autoFocus} placeholder={placeholder} value={value} onChange={(e) => onChange(e.target.value)} />
      </div>
    </div>
  );
}

/** Categorías de sus servidores que caen en los apartados del panel. */
function usePanelCats(sections: SectionId[]) {
  const s = settings.use();
  const [cats, setCats] = useState<(Category & { section: SectionId })[] | null>(null);
  useEffect(() => {
    let alive = true;
    setCats(null);
    Promise.allSettled(s.sources.flatMap((src) => (["movie", "series", "live"] as Kind[]).map((k) => categories(src, k)))).then((res) => {
      if (!alive) return;
      const all = res.flatMap((r) => (r.status === "fulfilled" ? r.value : []));
      const out = all.map((c) => ({ ...c, section: classify(c, s.overrides) })).filter((c) => sections.includes(c.section));
      out.sort((a, b) => sections.indexOf(a.section) - sections.indexOf(b.section));
      setCats(out);
    });
    return () => { alive = false; };
  }, [s.sources, s.overrides, sections.join()]);
  return cats;
}

const catKey = (c: Category) => `${c.sourceId}:${c.kind}:${c.id}`;

/** Rejilla de una categoría de sus servidores. */
function CategoryGrid({ cat }: { cat: Category }) {
  const [list, setList] = useState<Item[] | null>(null);
  const [limit, setLimit] = useState(120);
  useEffect(() => {
    setList(null); setLimit(120);
    loadItems([cat]).then((l) => setList(l.sort((a, b) => (b.added ?? 0) - (a.added ?? 0)))).catch(() => setList([]));
  }, [catKey(cat)]);
  if (!list) return <Spinner />;
  if (list.length === 0) return <Empty icon="(；一_一)" title="Nada por aquí" />;
  return (
    <>
      <div className={`grid ${cat.kind === "live" ? "wide" : ""}`}>
        {list.slice(0, limit).map((i, idx) => <Card key={`${i.sourceId}:${i.kind}:${i.id}`} index={idx} title={i.name} src={i.poster} shape={i.kind === "live" ? "wide" : "tall"} onClick={() => openItem(i)} badge={i.kind === "live" ? "EN VIVO" : undefined} />)}
      </div>
      {list.length > limit && <div style={{ textAlign: "center", marginTop: 24 }}><button className="btn" onClick={() => setLimit((l) => l + 120)}>Ver más</button></div>}
    </>
  );
}

/** Rejilla de una fuente integrada: populares o recientes, con "Ver más". */
function ExtGrid({ e }: { e: Installed }) {
  const [mode, setMode] = useState("popular");
  const [list, setList] = useState<MItem[] | null>(null);
  const [page, setPage] = useState(1);
  const [more, setMore] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");
  const img = useExtImg(e);
  const load = async (p: number) => {
    setBusy(true); setErr("");
    try {
      const r = mode === "popular" ? await ext.popular(String(e.id), p) : await ext.latest(String(e.id), p);
      setList((old) => (p === 1 ? r.list : [...(old ?? []), ...r.list]));
      setMore(!!r.hasNextPage && r.list.length > 0);
      setPage(p);
    } catch (x) { setErr(errText(x)); if (p === 1) setList([]); }
    setBusy(false);
  };
  useEffect(() => { setList(null); load(1); }, [e.id, mode]);
  return (
    <>
      <Chips id={`ext-${e.id}`} value={mode} onChange={setMode} options={[{ id: "popular", label: "Populares" }, { id: "latest", label: "Recientes" }]} />
      {err && <p className="err">{err}</p>}
      {!list ? <Spinner /> : list.length === 0 ? <Empty icon="(・・ )?" title="Sin resultados" /> : (
        <div className="grid">
          {list.map((it, i) => <Card key={it.link + i} index={i} title={it.name} src={img(it.imageUrl)} onClick={() => ui.set({ overlay: { kind: "ext", extId: String(e.id), link: it.link, name: it.name, imageUrl: img(it.imageUrl) } })} />)}
        </div>
      )}
      {more && <div style={{ textAlign: "center", marginTop: 24 }}><button className="btn" disabled={busy} onClick={() => load(page + 1)}>{busy ? "Cargando…" : "Ver más"}</button></div>}
    </>
  );
}

/** Un tipo de Explorar: segunda barra con "Todo", fuentes integradas y categorías, más su buscador. */
export function PanelPage({ panel }: { panel: PanelId }) {
  const meta = PANELS[panel];
  const s = settings.use();
  const unlocked = ui.use().hUnlocked;
  const installed = extStore.use().installed;
  const exts = Object.values(installed).filter((e) => (meta.exts as string[]).includes(categoryOf(e)) && (s.showNsfwExt || !e.isNsfw || panel !== "anime")
    // Manga normal (MangaDex) y Hentai manga comparten carpeta: se separan por +18.
    && (panel !== "manga" || !e.isNsfw) && (panel !== "hmanga" || !!e.isNsfw));
  const cats = usePanelCats(meta.sections);
  const [chip, setChip] = useState("all");
  const [q, setQ] = useState("");
  const [deb, setDeb] = useState("");
  useEffect(() => { setChip("all"); setQ(""); }, [panel]);
  useEffect(() => { const t = setTimeout(() => setDeb(q.trim()), 350); return () => clearTimeout(t); }, [q]);
  const adult = panel === "jav" || panel === "hentai" || panel === "hmanga";
  if (adult && s.hPin && !unlocked) return <PageWrap><HLock /></PageWrap>;

  const extOn = exts.find((e) => `ext:${e.id}` === chip);
  const catOn = cats?.find((c) => `cat:${catKey(c)}` === chip);
  const current = extOn || catOn ? chip : "all";
  const multi = meta.sections.length > 1;
  const secMeta = (id: SectionId) => SECTIONS.find((y) => y.id === id)!;
  const pick = (id: string) => { setChip(id); window.scrollTo({ top: 0, behavior: "smooth" }); };

  const chipEl = (id: string, label: string, extra?: React.ReactNode) => (
    <motion.button key={id} className={`cat-chip ${current === id ? "on" : ""}`} whileTap={{ scale: 0.95 }} onClick={() => pick(id)}>
      {current === id && <motion.span layoutId="cat-pill" className="cat-pill" style={{ background: `linear-gradient(135deg, ${meta.colors[0]}, ${meta.colors[1]})` }} transition={{ type: "spring", stiffness: 420, damping: 34 }} />}
      <span style={{ position: "relative", display: "inline-flex", alignItems: "center", gap: 6 }}>{extra}{label}</span>
    </motion.button>
  );

  return (
    <>
      {deb.length < 2 && (exts.length > 0 || (cats?.length ?? 0) > 0) && (
        <div className="cat-bar">
          {chipEl("all", "Todo")}
          {exts.map((e) => chipEl(`ext:${e.id}`, e.name, <img loading="lazy" decoding="async" src={e.iconUrl} alt="" referrerPolicy="no-referrer" style={{ width: 14, height: 14, borderRadius: 4 }} onError={(x) => ((x.target as HTMLImageElement).style.display = "none")} />))}
          {exts.length > 0 && (cats?.length ?? 0) > 0 && <span className="cat-sep" />}
          {cats?.map((c) => chipEl(`cat:${catKey(c)}`, c.name, multi ? <small className="muted">{secMeta(c.section).title}</small> : undefined))}
        </div>
      )}
      <PageWrap>
        <div className="eyebrow" style={{ color: meta.colors[0] }}>● {meta.subtitle}</div>
        <h1 className="page-title">{extOn ? extOn.name : catOn ? catOn.name : meta.title}</h1>
        <SearchBox value={q} onChange={setQ} placeholder={`Buscar en ${meta.title}…`} />
        {deb.length >= 2 ? (
          <SearchResults q={deb} sections={meta.sections} extCats={meta.exts} />
        ) : (
          <AnimatePresence mode="wait">
            <motion.div key={current} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} transition={{ duration: 0.18 }}>
              {extOn ? <ExtGrid e={extOn} /> : catOn ? <CategoryGrid cat={catOn} /> : (
                <>
                  {exts.map((e) => <ExtSourceRow key={e.id} e={e} />)}
                  {cats === null && s.sources.length > 0 && <Spinner />}
                  {cats && cats.length > 0 && (
                    <>
                      <div className="row-head"><h2>{exts.length ? "De sus servidores" : "Categorías"}</h2></div>
                      <div className="cat-tiles">
                        {cats.map((c, i) => {
                          const m = secMeta(c.section);
                          return (
                            <motion.button key={catKey(c)} className="cat-tile" initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: Math.min(i * 0.015, 0.4) }}
                              whileHover={{ y: -3 }} whileTap={{ scale: 0.96 }} onClick={() => pick(`cat:${catKey(c)}`)}
                              style={{ background: `linear-gradient(135deg, ${m.colors[0]}, ${m.colors[1]})` }}>
                              <b>{c.name}</b>{multi && <small>{m.title}</small>}
                            </motion.button>
                          );
                        })}
                      </div>
                    </>
                  )}
                  {exts.length === 0 && cats && cats.length === 0 && (
                    <Empty icon="(・・ )?" title="Aún no hay nada aquí">
                      <span>Ninguna categoría de sus fuentes cayó en {meta.title}.</span>
                      <button className="btn primary" onClick={() => go({ id: "settings" })}>Ir a Ajustes</button>
                    </Empty>
                  )}
                </>
              )}
            </motion.div>
          </AnimatePresence>
        )}
      </PageWrap>
    </>
  );
}

/** Buscador global (Ctrl+K). */
export function GlobalSearchPage({ initial = "" }: { initial?: string }) {
  const [q, setQ] = useState(initial);
  useEffect(() => { if (initial) setQ(initial); }, [initial]);
  const [deb, setDeb] = useState("");
  useEffect(() => { const t = setTimeout(() => setDeb(q.trim()), 350); return () => clearTimeout(t); }, [q]);
  return (
    <PageWrap>
      <div className="eyebrow"><Sparkles size={13} /> Todo a la vez</div>
      <h1 className="page-title">Buscar en todo</h1>
      <SearchBox value={q} onChange={setQ} placeholder="Películas, series, anime, manga, música…" autoFocus />
      {deb.length >= 2 ? <SearchResults q={deb} sections="all" extCats={["anime", "hentai", "jav", "manga"]} /> : (
        <Empty icon="(｀・ω・´)" title="¿Qué busca, señor?"><span>Escriba al menos 2 letras. Atajo: Ctrl + K.</span></Empty>
      )}
    </PageWrap>
  );
}

export function useGlobalShortcut() {
  const ref = useRef(false);
  useEffect(() => {
    if (ref.current) return;
    ref.current = true;
    const k = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") { e.preventDefault(); go({ id: "search" }); }
    };
    window.addEventListener("keydown", k);
  }, []);
}

