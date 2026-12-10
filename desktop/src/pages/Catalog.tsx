import { AnimatePresence, motion } from "framer-motion";
import { Lock, Play, Search } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { Card, Chips, Empty, PageWrap, Spinner, Shelf } from "../components/common";
import { categories, classify, items, playHeaders, SECTIONS, streamUrl, type Category, type Item, type Kind, type SectionId } from "../lib/catalog";
import { library, settings } from "../lib/store";
import { favToRef, hiddenRef, openRef } from "../lib/lists";
import { errText, go, play, ui } from "../lib/ui";

import { categoryOf, ext, extStore, type Installed, type MItem } from "../mangayomi/runtime";
import { proxiedSync, proxyPort } from "../lib/native";

const KINDS: Kind[] = ["live", "movie", "series"];

/** Fila con lo más reciente de una extensión (integrada o instalada). */
export function ExtSourceRow({ e }: { e: Installed }) {
  const [items, setItems] = useState<MItem[] | null>(null);
  const [err, setErr] = useState("");
  const [img, setImg] = useState<(u?: string) => string | undefined>(() => (u?: string) => u);
  useEffect(() => {
    const id = String(e.id);
    Promise.all([ext.imageHeaders(id), proxyPort()]).then(([h, port]) => {
      if (h) setImg(() => (u?: string) => (u ? proxiedSync(port, u, h) : u));
    });
    ext.latest(id, 1).then((r) => setItems(r.list.slice(0, 24))).catch((x) => { setErr(errText(x)); setItems([]); });
  }, [e.id]);
  return (
    <>
      <div className="row-head">
        <h2 className="row" style={{ gap: 10 }}>
          <img src={e.iconUrl} alt="" referrerPolicy="no-referrer" style={{ width: 22, height: 22, borderRadius: 6 }} onError={(x) => ((x.target as HTMLImageElement).style.display = "none")} />
          {e.name}
        </h2>
        <button className="link" onClick={() => go({ id: "ext", extId: String(e.id) })}>Ver todo y buscar</button>
      </div>
      {!items ? <div className="hscroll"><div className="spinner" style={{ margin: 30 }} /></div> : items.length === 0 ? (
        <p className="muted" style={{ fontSize: 13 }}>{err ? `No respondió: ${err}` : "Sin resultados"}</p>
      ) : (
        <Shelf className="hscroll">
          {items.map((it, i) => (
            <Card key={it.link + i} index={i} title={it.name} src={img(it.imageUrl)} onClick={() => ui.set({ overlay: { kind: "ext", extId: String(e.id), link: it.link, name: it.name, imageUrl: img(it.imageUrl) } })} />
          ))}
        </Shelf>
      )}
    </>
  );
}

/** Todas las categorías de todas las fuentes que caen en un apartado. */
export function useSectionCategories(section: SectionId) {
  const s = settings.use();
  const [cats, setCats] = useState<Category[] | null>(null);
  const [err, setErr] = useState("");
  useEffect(() => {
    let alive = true;
    setCats(null);
    const kinds = section === "live" ? ["live"] : section === "movies" ? ["movie"] : section === "series" ? ["series"] : KINDS;
    Promise.allSettled(s.sources.flatMap((src) => kinds.map((k) => categories(src, k as Kind)))).then((res) => {
      if (!alive) return;
      const all = res.flatMap((r) => (r.status === "fulfilled" ? r.value : []));
      const bad = res.find((r) => r.status === "rejected") as PromiseRejectedResult | undefined;
      if (bad) setErr(errText(bad.reason));
      setCats(all.filter((c) => classify(c, s.overrides) === section));
    });
    return () => { alive = false; };
  }, [section, s.sources, s.overrides]);
  return { cats, err };
}

export async function loadItems(cats: Category[]) {
  const s = settings.get();
  const res = await Promise.allSettled(cats.map((c) => items(s.sources.find((x) => x.id === c.sourceId)!, c.kind, c.id)));
  return res.flatMap((r) => (r.status === "fulfilled" ? r.value : []));
}

export const openItem = (item: Item) => {
  if (item.kind === "live" && !item.url?.startsWith("stremio://")) {
    const s = settings.get().sources.find((x) => x.id === item.sourceId)!;
    play({ url: streamUrl(s, item), headers: playHeaders(s), title: item.name, poster: item.poster, live: true, key: `${item.sourceId}:live:${item.id}` });
  } else ui.set({ overlay: { kind: "item", item } });
};

export function HLock() {
  const s = settings.use();
  const [pin, setPin] = useState("");
  useEffect(() => {
    if (pin.length === s.hPin.length && pin.length > 0) {
      if (pin === s.hPin) ui.set({ hUnlocked: true });
      else setTimeout(() => setPin(""), 300);
    }
  }, [pin]);
  useEffect(() => {
    const k = (e: KeyboardEvent) => {
      if (/^\d$/.test(e.key)) setPin((p) => (p + e.key).slice(0, s.hPin.length));
      if (e.key === "Backspace") setPin((p) => p.slice(0, -1));
    };
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  }, [s.hPin]);
  return (
    <div className="lock">
      <motion.div animate={{ rotate: [0, -8, 8, 0] }} transition={{ repeat: Infinity, repeatDelay: 2.5, duration: 0.5 }}><Lock size={42} color="var(--accent)" /></motion.div>
      <b>Apartado protegido</b>
      <div className="pin-dots">{[...s.hPin].map((_, i) => <span key={i} className={i < pin.length ? "f" : ""} />)}</div>
      <small className="muted">Escriba su PIN con el teclado</small>
    </div>
  );
}

const Plain = ({ children }: { children: React.ReactNode }) => <>{children}</>;

export function SectionPage({ section, embedded }: { section: SectionId; embedded?: boolean }) {
  const s = settings.use();
  const unlocked = ui.use().hUnlocked;
  const meta = SECTIONS.find((x) => x.id === section)!;
  const { cats, err } = useSectionCategories(section);
  const [cat, setCat] = useState("all");
  const [list, setList] = useState<Item[] | null>(null);
  const [q, setQ] = useState("");
  const [limit, setLimit] = useState(120);
  const adult = section === "hentai" || section === "jav";
  const installed = extStore.use().installed;
  const exts = Object.values(installed).filter((e) => categoryOf(e) === section && (s.showNsfwExt || !e.isNsfw));

  useEffect(() => { setCat("all"); setQ(""); }, [section]);
  useEffect(() => {
    if (!cats) return;
    setList(null);
    setLimit(120);
    const chosen = cat === "all" ? cats.slice(0, 8) : cats.filter((c) => `${c.sourceId}:${c.kind}:${c.id}` === cat);
    loadItems(chosen).then((l) => setList(l.sort((a, b) => (b.added ?? 0) - (a.added ?? 0))));
  }, [cats, cat]);

  const filtered = useMemo(() => {
    if (!list) return [];
    const n = q.trim().toLowerCase();
    return n ? list.filter((i) => i.name.toLowerCase().includes(n)) : list;
  }, [list, q]);

  if (adult && s.hPin && !unlocked) return embedded ? <HLock /> : <PageWrap><HLock /></PageWrap>;
  const Wrap = embedded ? Plain : PageWrap;

  return (
    <Wrap>
      {!embedded && <div className="eyebrow" style={{ color: meta.colors[0] }}>● {meta.subtitle}</div>}
      {!embedded && <h1 className="page-title">{meta.title}</h1>}
      <p className="page-sub">
        {exts.length > 0 && `${exts.length} fuentes integradas${s.sources.length ? " · " : ""}`}
        {s.sources.length === 0 ? "" : cats ? `${cats.length} categorías de sus servidores` : "Cargando categorías…"}{err && <span className="err"> · {err}</span>}
      </p>
      {exts.map((e) => <ExtSourceRow key={e.id} e={e} />)}
      {exts.length > 0 && cats && cats.length > 0 && <div className="row-head"><h2>De sus servidores</h2></div>}
      {exts.length > 0 && (!cats || cats.length === 0) ? null : s.sources.length === 0 ? (
        <Empty icon="(・・ )?" title="Aún no hay fuentes">
          <span>Añada un servidor Xtream (por ejemplo el de su PC) o una lista M3U.</span>
          <button className="btn primary" onClick={() => go({ id: "settings" })}>Ir a Ajustes</button>
        </Empty>
      ) : (
        <>
          {!embedded && (
            <div className="toolbar">
              <div className="search"><Search size={16} className="muted" /><input placeholder={`Buscar en ${meta.title}…`} value={q} onChange={(e) => setQ(e.target.value)} /></div>
            </div>
          )}
          {cats && cats.length > 1 && (
            <Chips id={`cats-${section}`} value={cat} onChange={setCat} options={[{ id: "all", label: "Todo" }, ...cats.map((c) => ({ id: `${c.sourceId}:${c.kind}:${c.id}`, label: c.name }))]} />
          )}
          {!list ? (
            <Spinner />
          ) : filtered.length === 0 ? (
            <Empty icon="(；一_一)" title="Nada por aquí" />
          ) : (
            <div className={`grid ${section === "live" ? "wide" : ""}`}>
              {filtered.slice(0, limit).map((i, idx) => (
                <Card key={`${i.sourceId}:${i.kind}:${i.id}`} index={idx} title={i.name} src={i.poster} shape={i.kind === "live" ? "wide" : "tall"} onClick={() => openItem(i)} badge={i.kind === "live" ? "EN VIVO" : undefined} />
              ))}
            </div>
          )}
          {filtered.length > limit && (
            <div style={{ textAlign: "center", marginTop: 24 }}><button className="btn" onClick={() => setLimit((l) => l + 120)}>Ver más</button></div>
          )}
        </>
      )}
    </Wrap>
  );
}

function Row({ section }: { section: SectionId }) {
  const meta = SECTIONS.find((x) => x.id === section)!;
  const { cats } = useSectionCategories(section);
  const [list, setList] = useState<Item[] | null>(null);
  useEffect(() => {
    if (cats?.length) loadItems(cats.slice(0, 3)).then((l) => setList(l.sort((a, b) => (b.added ?? 0) - (a.added ?? 0)).slice(0, 24)));
  }, [cats]);
  if (!cats?.length || !list?.length) return null;
  return (
    <>
      <div className="row-head"><h2>{meta.title}</h2><button className="link" onClick={() => go({ id: "section", section })}>Ver todo</button></div>
      <Shelf className="hscroll">
        {list.map((i, idx) => <Card key={i.id + idx} index={idx} title={i.name} src={i.poster} shape={i.kind === "live" ? "wide" : "tall"} onClick={() => openItem(i)} />)}
      </Shelf>
    </>
  );
}

function Hero({ items: list }: { items: Item[] }) {
  const [i, setI] = useState(0);
  useEffect(() => {
    const t = setInterval(() => setI((x) => (x + 1) % list.length), 7000);
    return () => clearInterval(t);
  }, [list.length]);
  const it = list[i];
  if (!it) return null;
  return (
    <div className="hero">
      <AnimatePresence mode="popLayout">
        <motion.img key={it.id} className="bg" src={it.poster} referrerPolicy="no-referrer" initial={{ opacity: 0, scale: 1.08 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0 }} transition={{ duration: 1.1 }} />
      </AnimatePresence>
      <div className="veil" />
      <AnimatePresence mode="wait">
        <motion.div key={it.id} className="content" initial={{ opacity: 0, x: -20 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0, x: 20 }} transition={{ duration: 0.45 }}>
          <span className="eyebrow">✦ Recién añadido</span>
          <h1>{it.name}</h1>
          <div className="row">
            <button className="btn white" onClick={() => openItem(it)}><Play size={16} fill="currentColor" /> Ver ahora</button>
          </div>
        </motion.div>
      </AnimatePresence>
      <div className="hero-dots">{list.map((_, k) => <span key={k} className={k === i ? "on" : ""} onClick={() => setI(k)} />)}</div>
    </div>
  );
}

export function HomePage() {
  const s = settings.use();
  const lib = library.use();
  const { cats } = useSectionCategories("movies");
  const { cats: animeCats } = useSectionCategories("anime");
  const [hero, setHero] = useState<Item[]>([]);
  useEffect(() => {
    const pool = [...(animeCats ?? []).slice(0, 2), ...(cats ?? []).slice(0, 2)];
    if (pool.length) loadItems(pool).then((l) => setHero(l.filter((x) => x.poster).sort((a, b) => (b.added ?? 0) - (a.added ?? 0)).slice(0, 6)));
  }, [cats, animeCats]);

  const installed = extStore.use().installed;
  const hExts = Object.values(installed).filter((e) => categoryOf(e) === "hentai").slice(0, 2);
  const continuing = lib.history.filter((h) => h.duration && h.position / h.duration < 0.95).slice(0, 20);
  const favs = Object.entries(lib.favorites).map(([k, f]) => favToRef(k, f)).filter((r) => !hiddenRef(r));

  return (
    <PageWrap>
      {s.sources.length === 0 && lib.history.length === 0 && Object.keys(installed).length === 0 ? (
        <Empty icon="(｡•̀ᴗ-)✧" title="¡Bienvenido a Just-Play!">
          <span>Añada su servidor Xtream (el de su PC), una lista M3U o instale extensiones de Mangayomi para empezar.</span>
          <div className="row" style={{ justifyContent: "center" }}>
            <button className="btn primary" onClick={() => go({ id: "settings" })}>Añadir fuente</button>
            <button className="btn" onClick={() => go({ id: "extensions" })}>Extensiones</button>
          </div>
        </Empty>
      ) : (
        <>
          {hero.length > 0 && <Hero items={hero} />}
          {continuing.length > 0 && (
            <>
              <div className="row-head"><h2>Continuar viendo</h2></div>
              <Shelf className="hscroll">
                {continuing.map((h, i) => <Card key={h.key} index={i} title={h.title} sub={h.subtitle} src={h.poster} shape="wide" progress={h.position / h.duration} onClick={() => play(h.play)} />)}
              </Shelf>
            </>
          )}
          {favs.length > 0 && (
            <>
              <div className="row-head"><h2>Mi lista</h2><button className="btn small" onClick={() => go({ id: "lists" })}>Ver todo</button></div>
              <Shelf className="hscroll">
                {favs.map((r, i) => <Card key={r.key} index={i} title={r.title} src={r.poster} onClick={() => openRef(r)} />)}
              </Shelf>
            </>
          )}
          {(["anime", "movies", "series", "live"] as SectionId[]).map((sec) => <Row key={sec} section={sec} />)}
          {s.showH && !s.hPin && <Row section="hentai" />}
          {s.showH && !s.hPin && hExts.map((e) => <ExtSourceRow key={e.id} e={e} />)}
        </>
      )}
    </PageWrap>
  );
}
