import { AnimatePresence, motion } from "framer-motion";
import { BookOpen, ChevronRight, Clapperboard, Download, Flame, Home, Menu, Music2, Puzzle, Radio, Settings, Sparkles, Star, Tv, Film, Heart, Grid2x2, Library, Search } from "lucide-react";
import { useEffect, type ReactNode } from "react";
import { ExtDetail, ItemDetail, Reader } from "./components/Detail";
import { Player } from "./components/Player";
import { Splash } from "./components/Splash";
import { MusicBar } from "./components/MusicBar";
import { toggle as toggleMusic, useMusic } from "./lib/musicplayer";
import { SECTIONS, type SectionId } from "./lib/catalog";
import { downloads } from "./lib/native";
import { settings } from "./lib/store";
import { startSync } from "./lib/sync";
import { startAiringAlerts } from "./lib/airing";
import { startMangaAlerts } from "./lib/mangaalerts";
import { go, ui, type Page } from "./lib/ui";
import { AniListPage } from "./pages/AniList";
import { HomePage, SectionPage } from "./pages/Catalog";
import { DownloadsPage, OfflineReader } from "./pages/Downloads";
import { ExtensionsPage, ExtSourcePage } from "./pages/Extensions";
import { MusicPage } from "./pages/Music";
import { ListPage, ListsPage } from "./pages/Lists";
import { ExplorePage, GlobalSearchPage, PanelPage, useGlobalShortcut } from "./pages/Panels";
import { SettingsPage } from "./pages/Settings";
import { extStore } from "./mangayomi/runtime";

const ICONS: Record<SectionId, ReactNode> = {
  anime: <Sparkles size={18} />,
  hentai: <Flame size={18} />,
  jav: <Heart size={18} />,
  manga: <BookOpen size={18} />,
  movies: <Film size={18} />,
  series: <Tv size={18} />,
  live: <Radio size={18} />,
  other: <Grid2x2 size={18} />,
};

const same = (a: Page, b: Page) => JSON.stringify(a) === JSON.stringify(b);

function NavItem({ page, icon, label, badge }: { page: Page; icon: ReactNode; label: string; badge?: number }) {
  const current = ui.use().page;
  const active = same(current, page);
  return (
    <motion.button className={`nav-item ${active ? "active" : ""}`} onClick={() => go(page)} whileTap={{ scale: 0.97 }}>
      {active && <motion.div layoutId="nav-pill" className="pill" transition={{ type: "spring", stiffness: 420, damping: 36 }} />}
      {icon}
      <span>{label}</span>
      {!!badge && <span className="nav-badge">{badge}</span>}
    </motion.button>
  );
}

function Sidebar() {
  const s = settings.use();
  const dl = downloads.use().items.filter((d) => !["done", "error", "cancelled"].includes(d.stage)).length;
  const exts = Object.values(extStore.use().installed).filter((e) => !e.builtin);
  return (
    <aside className="sidebar">
      <div className="brand"><div className="brand-logo"><Clapperboard size={18} color="white" /></div>Just-Play</div>
      <NavItem page={{ id: "home" }} icon={<Home size={18} />} label="Inicio" />
      <NavItem page={{ id: "explore" }} icon={<Grid2x2 size={18} />} label="Explorar" />
      <NavItem page={{ id: "music" }} icon={<Music2 size={18} />} label="Música" />
      <NavItem page={{ id: "search" }} icon={<Search size={18} />} label="Buscar" />
      <NavItem page={{ id: "lists" }} icon={<Library size={18} />} label="Mi biblioteca" />
      <div className="nav-label">Más</div>
      <NavItem page={{ id: "extensions" }} icon={<Puzzle size={18} />} label="Extensiones" />
      {exts.slice(0, 6).map((e) => (
        <NavItem key={e.id} page={{ id: "ext", extId: String(e.id) }} icon={<img loading="lazy" decoding="async" src={e.iconUrl} alt="" referrerPolicy="no-referrer" style={{ width: 18, height: 18, borderRadius: 5 }} />} label={e.name} />
      ))}
      <NavItem page={{ id: "anilist" }} icon={<Star size={18} />} label="AniList" />
      <NavItem page={{ id: "downloads" }} icon={<Download size={18} />} label="Descargas" badge={dl} />
      <div style={{ flex: 1 }} />
      <NavItem page={{ id: "settings" }} icon={<Settings size={18} />} label="Ajustes" />
    </aside>
  );
}

/** Pestañas de abajo en el móvil (Android): sin barra lateral, botones del tamaño del dedo. */
const TABS: { page: Page; icon: ReactNode; label: string; match: Page["id"][] }[] = [
  { page: { id: "home" }, icon: <Home size={22} />, label: "Inicio", match: ["home", "section"] },
  { page: { id: "explore" }, icon: <Grid2x2 size={22} />, label: "Explorar", match: ["explore", "panel", "ext"] },
  { page: { id: "music" }, icon: <Music2 size={22} />, label: "Música", match: ["music"] },
  { page: { id: "search" }, icon: <Search size={22} />, label: "Buscar", match: ["search"] },
  { page: { id: "lists" }, icon: <Library size={22} />, label: "Biblioteca", match: ["lists", "list"] },
  { page: { id: "more" }, icon: <Menu size={22} />, label: "Más", match: ["more", "extensions", "anilist", "downloads", "settings"] },
];

function BottomTabs() {
  const current = ui.use().page;
  const dl = downloads.use().items.filter((d) => !["done", "error", "cancelled"].includes(d.stage)).length;
  return (
    <nav className="bottom-tabs">
      {TABS.map((t) => {
        const on = t.match.includes(current.id);
        return (
          <button key={t.label} className={on ? "on" : ""} onClick={() => go(t.page)}>
            {on && <motion.div layoutId="tab-pill" className="tab-pill" transition={{ type: "spring", stiffness: 420, damping: 36 }} />}
            {t.icon}
            <span>{t.label}</span>
            {t.page.id === "more" && dl > 0 && <i className="tab-badge">{dl}</i>}
          </button>
        );
      })}
    </nav>
  );
}

function MorePage() {
  const items: { page: Page; icon: ReactNode; label: string }[] = [
    { page: { id: "extensions" }, icon: <Puzzle size={20} />, label: "Extensiones" },
    { page: { id: "anilist" }, icon: <Star size={20} />, label: "AniList" },
    { page: { id: "downloads" }, icon: <Download size={20} />, label: "Descargas" },
    { page: { id: "settings" }, icon: <Settings size={20} />, label: "Ajustes" },
  ];
  return (
    <div className="page">
      <h1 className="page-title">Más</h1>
      <div className="more-list">
        {items.map((it) => (
          <button key={it.label} className="more-item" onClick={() => go(it.page)}>
            <span className="more-icon">{it.icon}</span>
            <b>{it.label}</b>
            <ChevronRight size={18} />
          </button>
        ))}
      </div>
    </div>
  );
}

function CurrentPage({ page }: { page: Page }) {
  switch (page.id) {
    case "home": return <HomePage />;
    case "section": return <SectionPage section={page.section as SectionId} />;
    case "extensions": return <ExtensionsPage />;
    case "ext": return <ExtSourcePage extId={page.extId} />;
    case "downloads": return <DownloadsPage />;
    case "music": return <MusicPage />;
    case "anilist": return <AniListPage />;
    case "lists": return <ListsPage />;
    case "panel": return <PanelPage panel={page.panel} />;
    case "search": return <GlobalSearchPage initial={page.q} />;
    case "explore": return <ExplorePage />;
    case "list": return <ListPage listId={page.listId} />;
    case "settings": return <SettingsPage />;
    case "more": return <MorePage />;
  }
}

export function App() {
  useGlobalShortcut();
  useEffect(startSync, []);
  useEffect(startAiringAlerts, []);
  useEffect(startMangaAlerts, []);
  const { page, player, overlay, toasts } = ui.use();
  const music = useMusic();
  // Al abrir un vídeo, la música se pausa.
  useEffect(() => { if (player && music.playing) toggleMusic(); }, [player?.key]);
  return (
    <div className="app">
      <div className="backdrop-glow" />
      <Sidebar />
      <main className={`main ${music.index >= 0 ? "has-music" : ""}`}>
        <AnimatePresence mode="wait">
          <motion.div key={JSON.stringify(page)}>
            <CurrentPage page={page} />
          </motion.div>
        </AnimatePresence>
      </main>
      <AnimatePresence>
        {overlay?.kind === "item" && <ItemDetail key="item" item={overlay.item} />}
        {overlay?.kind === "ext" && <ExtDetail key="ext" {...overlay} />}
        {overlay?.kind === "reader" && <Reader key="reader" {...overlay} />}
        {overlay?.kind === "offreader" && <OfflineReader key="offreader" {...overlay} />}
      </AnimatePresence>
      <MusicBar />
      <BottomTabs />
      <AnimatePresence>{player && <Player key={player.key} req={player} />}</AnimatePresence>
      <div className="toasts">
        <AnimatePresence>
          {toasts.map((t) => (
            <motion.div key={t.id} className="toast" layout initial={{ opacity: 0, x: 40, scale: 0.95 }} animate={{ opacity: 1, x: 0, scale: 1 }} exit={{ opacity: 0, x: 40 }}>
              <span className={t.kind === "err" ? "err" : t.kind === "ok" ? "ok" : ""}>{t.kind === "err" ? "✕" : "✓"}</span>
              {t.text}
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
      <Splash />
    </div>
  );
}
