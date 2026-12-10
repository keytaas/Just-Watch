import { motion } from "framer-motion";
import { Download, RefreshCw, Search, Settings2, Trash2 } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { Card, Chips, Empty, PageWrap, Spinner, Tabs } from "../components/common";
import { settings } from "../lib/store";
import { proxiedSync, proxyPort } from "../lib/native";
import { errText, go, toast, ui } from "../lib/ui";
import { disconnectPrivate, ext, extStore, fetchAllRepos, install, isAnime, privRepo, syncPrivate, uninstall, type ExtInfo, type MItem } from "../mangayomi/runtime";

const LANGS: Record<string, string> = { all: "Varios", es: "Español", en: "Inglés", ja: "Japonés", pt: "Portugués", fr: "Francés", ar: "Árabe", id: "Indonesio", ta: "Tamil", hi: "Hindi" };

function ExtRow({ e, installed, onInstall, builtin }: { e: ExtInfo; installed?: string; onInstall?: () => void; builtin?: boolean }) {
  const [busy, setBusy] = useState(false);
  const dart = e.sourceCodeLanguage === 0;
  const update = installed && installed !== e.version;
  return (
    <div className="episode" style={{ cursor: installed ? "pointer" : "default" }} onClick={() => installed && go({ id: "ext", extId: String(e.id) })}>
      <img loading="lazy" decoding="async" src={e.iconUrl} alt="" referrerPolicy="no-referrer" style={{ width: 40, height: 40, borderRadius: 10, background: "#222" }} onError={(x) => ((x.target as HTMLImageElement).style.visibility = "hidden")} />
      <div className="t">
        <div>{e.name} {e.isNsfw && <span className="err" style={{ fontSize: 11 }}>+18</span>}</div>
        <small>{builtin && <span className="ok">Repo privado · </span>}{LANGS[e.lang] ?? e.lang} · {isAnime(e) ? "Anime" : "Manga"} · v{e.version}{dart ? " · Dart (no compatible)" : ""}</small>
      </div>
      {!builtin && !dart && (!installed || update) && (
        <button
          className="btn small primary"
          disabled={busy}
          onClick={async (x) => {
            x.stopPropagation();
            setBusy(true);
            try {
              await install(e);
              toast(`${e.name} instalada`, "ok");
              onInstall?.();
            } catch (err) {
              toast(errText(err), "err");
            } finally {
              setBusy(false);
            }
          }}
        >
          <Download size={14} /> {update ? "Actualizar" : "Instalar"}
        </button>
      )}
      {installed && !builtin && (
        <button className="icon-btn" title="Quitar" onClick={(x) => { x.stopPropagation(); uninstall(String(e.id)); }}><Trash2 size={15} /></button>
      )}
    </div>
  );
}

/** Repositorio privado de GitHub con las fuentes propias (se descargan con un token de solo lectura). */
function PrivateRepoPanel() {
  const r = privRepo.use();
  const [url, setUrl] = useState(r.url);
  const [token, setToken] = useState("");
  const [busy, setBusy] = useState(false);
  const count = Object.values(extStore.use().installed).filter((e) => e.builtin).length;
  const run = async () => {
    privRepo.set({ url: url.trim(), ...(token.trim() ? { token: token.trim() } : {}) });
    setToken("");
    setBusy(true);
    await syncPrivate();
    setBusy(false);
  };
  return (
    <div className="panel">
      <h3>Mis fuentes (repositorio privado)</h3>
      <p className="hint">Pegue la dirección de su repositorio de extensiones en GitHub y un token de solo lectura. Se actualizan solas al abrir la app. El filtro de contenido con menores siempre está activo.</p>
      <div className="row" style={{ marginBottom: 6 }}>
        <input className="input grow" placeholder="https://github.com/usuario/repo" value={url} onChange={(e) => setUrl(e.target.value)} />
      </div>
      <div className="row">
        <input className="input grow" type="password" placeholder={r.token ? "Token guardado (escriba otro para cambiarlo)" : "Token de GitHub (github_pat_…)"} value={token} onChange={(e) => setToken(e.target.value)} />
        <button className="btn primary" disabled={busy || !url.trim() || (!r.token && !token.trim())} onClick={run}>
          <RefreshCw size={14} className={busy ? "spin" : ""} /> {count ? "Buscar actualizaciones" : "Conectar y descargar"}
        </button>
        {(r.token || count > 0) && <button className="icon-btn" title="Desconectar y borrar" onClick={() => { disconnectPrivate(); setUrl(""); }}><Trash2 size={15} /></button>}
      </div>
      {r.status && <p className="muted" style={{ fontSize: 12, marginTop: 8 }}>{r.status}</p>}
    </div>
  );
}

export function ExtensionsPage() {
  const st = extStore.use();
  const s = settings.use();
  const [tab, setTab] = useState<"installed" | "browse">(Object.keys(st.installed).length ? "installed" : "browse");
  const [all, setAll] = useState<ExtInfo[] | null>(null);
  const [errors, setErrors] = useState<string[]>([]);
  const [q, setQ] = useState("");
  const [type, setType] = useState("all");
  const [repo, setRepo] = useState("");

  const refresh = () => {
    setAll(null);
    fetchAllRepos().then(({ exts, errors }) => { setAll(exts); setErrors(errors); });
  };
  useEffect(() => { if (tab === "browse" && !all) refresh(); }, [tab]);

  const installed = Object.values(st.installed);
  const list = useMemo(() => {
    const n = q.toLowerCase();
    return (all ?? [])
      .filter((e) => (s.showNsfwExt || !e.isNsfw) && (type === "all" || (type === "anime") === isAnime(e)) && e.name.toLowerCase().includes(n))
      .sort((a, b) => Number(a.sourceCodeLanguage === 0) - Number(b.sourceCodeLanguage === 0) || a.name.localeCompare(b.name));
  }, [all, q, type, s.showNsfwExt]);

  return (
    <PageWrap>
      <div className="eyebrow">● Compatibles con Mangayomi</div>
      <h1 className="page-title">Extensiones</h1>
      <p className="page-sub">Anime y manga desde extensiones JavaScript de Mangayomi, en un entorno aislado.</p>
      <PrivateRepoPanel />
      <Tabs id="ext" value={tab} onChange={setTab} options={[{ id: "installed", label: `Instaladas (${installed.length})` }, { id: "browse", label: "Explorar" }]} />
      {tab === "installed" ? (
        installed.length === 0 ? (
          <Empty icon="(っ˘ω˘ς )" title="No hay extensiones instaladas"><button className="btn primary" onClick={() => setTab("browse")}>Explorar repositorios</button></Empty>
        ) : (
          <div className="episodes">{installed.filter((e) => s.showNsfwExt || !e.isNsfw).sort((a, b) => Number(!!b.builtin) - Number(!!a.builtin) || a.name.localeCompare(b.name)).map((e) => <ExtRow key={e.id} e={e} installed={e.version} builtin={e.builtin} />)}</div>
        )
      ) : (
        <>
          <div className="toolbar">
            <div className="search"><Search size={16} className="muted" /><input placeholder="Buscar extensión…" value={q} onChange={(e) => setQ(e.target.value)} /></div>
            <button className="btn" onClick={refresh}><RefreshCw size={15} /> Recargar</button>
          </div>
          <Chips id="exttype" value={type} onChange={setType} options={[{ id: "all", label: "Todo" }, { id: "anime", label: "Anime" }, { id: "manga", label: "Manga" }]} />
          <div className="panel">
            <h3>Repositorios</h3>
            <p className="hint">Pegue la URL de un anime_index.json o index.json de cualquier repositorio de Mangayomi.</p>
            {s.extRepos.map((r) => (
              <div key={r} className="row" style={{ marginBottom: 6 }}>
                <code className="grow muted" style={{ fontSize: 12, overflow: "hidden", textOverflow: "ellipsis" }}>{r}</code>
                <button className="icon-btn" onClick={() => settings.set({ extRepos: s.extRepos.filter((x) => x !== r) })}><Trash2 size={14} /></button>
              </div>
            ))}
            <div className="row">
              <input className="input grow" placeholder="https://…/anime_index.json" value={repo} onChange={(e) => setRepo(e.target.value)} />
              <button className="btn" onClick={() => { if (repo.trim()) { settings.set({ extRepos: [...s.extRepos, repo.trim()] }); setRepo(""); setTimeout(refresh, 50); } }}>Añadir</button>
            </div>
            {errors.map((e) => <p key={e} className="err" style={{ fontSize: 12 }}>{e}</p>)}
          </div>
          {!all ? <Spinner label="Leyendo repositorios…" /> : (
            <div className="episodes">{list.map((e) => <ExtRow key={`${e.repo}:${e.id}`} e={e} installed={st.installed[String(e.id)]?.version} />)}</div>
          )}
        </>
      )}
    </PageWrap>
  );
}

export function ExtSourcePage({ extId }: { extId: string }) {
  const e = extStore.use().installed[extId];
  const [mode, setMode] = useState<"popular" | "latest" | "search" | "prefs">("popular");
  const [q, setQ] = useState("");
  const [items, setItems] = useState<MItem[] | null>(null);
  const [page, setPage] = useState(1);
  const [more, setMore] = useState(false);
  const [err, setErr] = useState("");
  const [prefs, setPrefs] = useState<any[]>([]);
  const [imgHeaders, setImgHeaders] = useState<Record<string, string> | null>(null);
  const [port, setPort] = useState(0);
  useEffect(() => { ext.imageHeaders(extId).then(setImgHeaders); proxyPort().then(setPort); }, [extId]);
  const img = (u?: string) => (u && imgHeaders && port ? proxiedSync(port, u, imgHeaders) : u);

  useEffect(() => { ext.meta(extId).then((m) => setPrefs(m.prefs)).catch((x) => setErr(errText(x))); }, [extId]);

  const load = async (p: number, reset: boolean) => {
    setErr("");
    if (reset) setItems(null);
    try {
      const r = mode === "latest" ? await ext.latest(extId, p) : mode === "search" ? await ext.search(extId, q, p) : await ext.popular(extId, p);
      setItems((old) => (reset ? r.list : [...(old ?? []), ...r.list]));
      setMore(r.hasNextPage && r.list.length > 0);
      setPage(p);
    } catch (x) {
      setErr(errText(x));
      setItems((old) => old ?? []);
    }
  };
  useEffect(() => { if (mode !== "search" && mode !== "prefs") load(1, true); }, [mode, extId]);

  if (!e) return <PageWrap><Empty icon="(・_・;)" title="Extensión no instalada" /></PageWrap>;
  return (
    <PageWrap>
      <div className="row" style={{ marginBottom: 6 }}>
        <img loading="lazy" decoding="async" src={e.iconUrl} alt="" referrerPolicy="no-referrer" style={{ width: 44, height: 44, borderRadius: 12 }} onError={(x) => ((x.target as HTMLImageElement).style.visibility = "hidden")} />
        <div>
          <h1 className="page-title" style={{ margin: 0 }}>{e.name}</h1>
          <small className="muted">{e.baseUrl}</small>
        </div>
      </div>
      <div style={{ height: 16 }} />
      <div className="toolbar">
        <Tabs id="extmode" value={mode} onChange={setMode} options={[{ id: "popular", label: "Populares" }, { id: "latest", label: "Recientes" }, { id: "search", label: "Buscar" }, ...(prefs.length ? [{ id: "prefs" as const, label: "Opciones" }] : [])]} />
        {mode === "search" && (
          <form className="search" style={{ marginBottom: 20 }} onSubmit={(x) => { x.preventDefault(); load(1, true); }}>
            <Search size={16} className="muted" /><input autoFocus placeholder="Título…" value={q} onChange={(x) => setQ(x.target.value)} />
          </form>
        )}
      </div>
      {err && <p className="err">{err}</p>}
      {mode === "prefs" ? (
        <div className="panel">
          <h3><Settings2 size={18} /> Opciones de la extensión</h3>
          {prefs.map((p) => {
            const lp = p.listPreference;
            const sw = p.switchPreferenceCompat ?? p.checkBoxPreference;
            const cur = e.prefs[p.key];
            return (
              <div key={p.key} className="field">
                <label>{lp?.title ?? sw?.title ?? p.editTextPreference?.title ?? p.key}</label>
                {lp ? (
                  <select className="input" value={String(cur ?? lp.entryValues?.[lp.valueIndex ?? 0] ?? "")} onChange={(x) => ext.setPref(extId, p.key, x.target.value)}>
                    {lp.entries.map((en: string, i: number) => <option key={i} value={lp.entryValues[i]}>{en}</option>)}
                  </select>
                ) : sw ? (
                  <select className="input" value={String(cur ?? sw.value)} onChange={(x) => ext.setPref(extId, p.key, x.target.value === "true")}>
                    <option value="true">Sí</option><option value="false">No</option>
                  </select>
                ) : (
                  <input className="input" defaultValue={String(cur ?? p.editTextPreference?.value ?? "")} onBlur={(x) => ext.setPref(extId, p.key, x.target.value)} />
                )}
              </div>
            );
          })}
        </div>
      ) : !items ? (
        mode === "search" && !q ? null : <Spinner label="Preguntando a la extensión…" />
      ) : items.length === 0 ? (
        <Empty icon="(；一_一)" title="Sin resultados" />
      ) : (
        <>
          <div className="grid">
            {items.map((it, i) => (
              <Card key={it.link + i} index={i % 30} title={it.name} src={img(it.imageUrl)} onClick={() => ui.set({ overlay: { kind: "ext", extId, link: it.link, name: it.name, imageUrl: img(it.imageUrl) } })} />
            ))}
          </div>
          {more && (
            <motion.div style={{ textAlign: "center", marginTop: 24 }} initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
              <button className="btn" onClick={() => load(page + 1, false)}>Cargar más</button>
            </motion.div>
          )}
        </>
      )}
    </PageWrap>
  );
}
