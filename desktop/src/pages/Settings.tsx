import { open } from "@tauri-apps/plugin-dialog";
import { motion } from "framer-motion";
import { Clapperboard, Download, FolderOpen, Gauge, RefreshCw, Server, ShieldCheck, Sparkles, Trash2 } from "lucide-react";
import { useState } from "react";
import { Chibi, PageWrap, Switch, Tabs } from "../components/common";
import { anilistLogin } from "../lib/anilist";
import { clearCatalogCache, testXtream } from "../lib/catalog";
import { DAV_PRESETS, davTest, jfTest, stTest } from "../lib/moresources";
import { checkFolder, jellyfinTest, openExternal } from "../lib/native";
import { settings, uid, type SourceConfig } from "../lib/store";
import { syncBusy, syncHome, syncNow, syncState } from "../lib/sync";
import { network } from "../lib/datasaver";
import { errText, toast } from "../lib/ui";

type NewKind = "xtream" | "m3u" | "jellyfin" | "stremio" | "webdav" | "putio" | "torbox";
const KIND_LABEL: Record<NewKind, string> = { xtream: "Xtream Codes", m3u: "Lista M3U", jellyfin: "Jellyfin", stremio: "Stremio", webdav: "WebDAV", putio: "Put.io", torbox: "TorBox" };
const badge = (x: SourceConfig) =>
  x.kind === "xtream" ? "XC" : x.kind === "m3u" ? "M3U" : x.kind === "jellyfin" ? "JF" : x.kind === "stremio" ? "ST" : x.flavor === "putio" ? "PIO" : x.flavor === "torbox" ? "TB" : "DAV";
const where = (x: SourceConfig) => ("url" in x ? x.url : x.server || (x.kind === "webdav" && x.flavor && x.flavor !== "webdav" ? DAV_PRESETS[x.flavor] : ""));

/** Intro al abrir la app. */
function SplashPanel() {
  const s = settings.use();
  return (
    <div className="panel">
      <h3><Sparkles size={18} /> Al abrir la app</h3>
      <div className="toggle-row"><div>Sonidito al abrir la app<small>La animación de la mascota sale siempre; esto solo quita el sonido</small></div><Switch on={s.splashSound !== false} onChange={(v) => settings.set({ splashSound: v })} /></div>
      <div className="settings-foot"><Chibi mood="smile" size={64} />Just-Play, a su servicio ✧</div>
    </div>
  );
}

/** Sincronización con el iPhone por Jellyfin. */
function SyncPanel() {
  settings.use();
  const st = syncState.use();
  const { busy } = syncBusy.use();
  const home = syncHome();
  const when = st.last ? new Date(st.last).toLocaleString("es", { dateStyle: "short", timeStyle: "short" }) : "todavía no";
  return (
    <div className="panel">
      <h3><RefreshCw size={18} /> Sincronización con el iPhone</h3>
      {home ? (
        <>
          <div className="toggle-row"><div>Sincronizar con {home.label}<small>«Continuar viendo», «Mi lista» y la sesión de AniList (inicie sesión en un equipo y el otro la recibe)</small></div><Switch on={st.enabled} onChange={(v) => { syncState.set({ enabled: v }); if (v) void syncNow(); }} /></div>
          <div className="row" style={{ marginTop: 10 }}>
            <button className="btn" disabled={busy} onClick={() => void syncNow(true)}>{busy ? "Sincronizando…" : "Sincronizar ahora"}</button>
            <span className={st.error ? "err" : "hint"}>{st.error ? `✗ ${st.error}` : `Última vez: ${when}`}</span>
          </div>
          <p className="hint" style={{ marginTop: 10 }}>Se guarda en su Jellyfin. Use el mismo usuario de Jellyfin aquí y en el iPhone.</p>
        </>
      ) : (
        <p className="hint">Añada su Jellyfin como fuente (o su URL y clave API en «Descargas y Jellyfin») para sincronizar con Just-Play del iPhone.</p>
      )}
    </div>
  );
}

function Sources() {
  const s = settings.use();
  const [kind, setKind] = useState<NewKind>("xtream");
  const [f, setF] = useState({ name: "", server: "", user: "", pass: "", url: "" });
  const [busy, setBusy] = useState(false);

  const add = async () => {
    setBusy(true);
    try {
      let src: SourceConfig;
      if (kind === "xtream") {
        src = { id: uid(), kind, name: f.name || f.server, server: f.server, user: f.user, pass: f.pass };
        await testXtream(src);
      } else if (kind === "m3u") {
        src = { id: uid(), kind, name: f.name || "Lista M3U", url: f.url };
      } else if (kind === "jellyfin") {
        src = { id: uid(), kind, name: f.name || "Jellyfin", server: f.server, user: f.user, pass: f.pass };
        await jfTest(src);
      } else if (kind === "stremio") {
        src = { id: uid(), kind, name: f.name || "Stremio", url: f.url };
        const n = await stTest(src);
        if (!f.name && n) src.name = n;
      } else {
        src = { id: uid(), kind: "webdav", flavor: kind, name: f.name || KIND_LABEL[kind], server: f.server, user: f.user, pass: f.pass };
        await davTest(src);
      }
      settings.set({ sources: [...s.sources, src] });
      clearCatalogCache();
      setF({ name: "", server: "", user: "", pass: "", url: "" });
      toast(`Fuente «${src.name}» añadida`, "ok");
    } catch (e) {
      toast(errText(e), "err");
    } finally {
      setBusy(false);
    }
  };

  const usesUrl = kind === "m3u" || kind === "stremio";
  const serverPh = kind === "jellyfin" ? "http://192.168.1.10:8096" : kind === "putio" ? `Vacío = ${DAV_PRESETS.putio}` : kind === "torbox" ? `Vacío = ${DAV_PRESETS.torbox}` : kind === "webdav" ? "https://servidor/webdav" : "http://servidor:8080";
  const userLabel = kind === "jellyfin" ? "Usuario (vacío si usa clave de API)" : kind === "torbox" ? "Correo de TorBox" : "Usuario";
  const passLabel = kind === "jellyfin" ? "Contraseña o clave de API" : "Contraseña";
  const hint: Partial<Record<NewKind, string>> = {
    jellyfin: "Bibliotecas en sus apartados y cada lista de Jellyfin (como la de MeTube) como categoría «Lista: …» en Películas.",
    stremio: "Pegue la URL del manifest. Al reproducir se piden streams a todos sus add-ons de Stremio (p. ej. uno configurado con TorBox o Put.io).",
    webdav: "Cada carpeta principal se vuelve una categoría con todos sus vídeos.",
    putio: "Usa el WebDAV de Put.io con su usuario y contraseña.",
    torbox: "Usa el WebDAV de TorBox con su correo y contraseña.",
  };

  return (
    <div className="panel">
      <h3><Server size={18} /> Fuentes</h3>
      <p className="hint">Xtream Codes (incluido el de su PC), M3U, Jellyfin, add-ons de Stremio, WebDAV, Put.io y TorBox. Las categorías se reparten solas entre Anime, Hentai, JAV, Películas, Series y TV.</p>
      {s.sources.map((x) => (
        <div key={x.id} className="episode" style={{ cursor: "default", marginBottom: 8 }}>
          <div className="num">{badge(x)}</div>
          <div className="t"><div>{x.name}</div><small>{where(x)}</small></div>
          <button className="icon-btn" onClick={() => { settings.set({ sources: s.sources.filter((y) => y.id !== x.id) }); clearCatalogCache(); }}><Trash2 size={15} /></button>
        </div>
      ))}
      <div className="row" style={{ margin: "14px 0 10px", flexWrap: "wrap" }}>
        {(Object.keys(KIND_LABEL) as NewKind[]).map((k) => (
          <button key={k} className={`chip ${kind === k ? "on" : ""}`} style={kind === k ? { background: "var(--grad)" } : undefined} onClick={() => setKind(k)}>{KIND_LABEL[k]}</button>
        ))}
      </div>
      {hint[kind] && <p className="hint">{hint[kind]}</p>}
      <div className="field"><label>Nombre</label><input className="input" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></div>
      {usesUrl ? (
        <div className="field"><label>{kind === "m3u" ? "URL de la lista" : "URL del add-on"}</label><input className="input" placeholder={kind === "m3u" ? "https://…/lista.m3u" : "https://…/manifest.json"} value={f.url} onChange={(e) => setF({ ...f, url: e.target.value })} /></div>
      ) : (
        <>
          <div className="field"><label>Servidor</label><input className="input" placeholder={serverPh} value={f.server} onChange={(e) => setF({ ...f, server: e.target.value })} /></div>
          <div className="row">
            <div className="field grow"><label>{userLabel}</label><input className="input" value={f.user} onChange={(e) => setF({ ...f, user: e.target.value })} /></div>
            <div className="field grow"><label>{passLabel}</label><input className="input" type="password" value={f.pass} onChange={(e) => setF({ ...f, pass: e.target.value })} /></div>
          </div>
        </>
      )}
      <button className="btn primary" disabled={busy} onClick={add}>{busy ? "Comprobando…" : "Añadir fuente"}</button>
    </div>
  );
}

function FolderField({ label, value, onChange, placeholder }: { label: string; value: string; onChange: (v: string) => void; placeholder: string }) {
  const [ok, setOk] = useState<boolean | null>(null);
  const pick = async () => {
    const d = await open({ directory: true, defaultPath: value || undefined });
    if (typeof d === "string") { onChange(d); check(d); }
  };
  const check = (p: string) => checkFolder(p).then(setOk).catch((e) => { setOk(false); toast(errText(e), "err"); });
  return (
    <div className="field">
      <label>{label} {ok === true && <span className="ok">· accesible ✓</span>}{ok === false && <span className="err">· no accesible</span>}</label>
      <div className="row">
        <input className="input grow" placeholder={placeholder} value={value} onChange={(e) => onChange(e.target.value)} onBlur={(e) => e.target.value && check(e.target.value)} />
        <button className="btn" onClick={pick}><FolderOpen size={15} /> Elegir</button>
      </div>
    </div>
  );
}

export function SettingsPage() {
  const s = settings.use();
  const [jf, setJf] = useState("");
  const [tab, setTab] = useState<"sources" | "downloads" | "jellyfin" | "account">(() => (sessionStorage.getItem("jw.settings.tab") as "sources") || "sources");
  const pick = (t: typeof tab) => { setTab(t); sessionStorage.setItem("jw.settings.tab", t); };

  return (
    <PageWrap>
      <div className="eyebrow">● Configuración</div>
      <h1 className="page-title">Ajustes</h1>
      <p className="page-sub">Todo se guarda en este ordenador; si sincroniza, «Continuar viendo», «Mi lista» y su sesión de AniList también en su Jellyfin.</p>
      <Tabs id="settings" value={tab} onChange={pick} options={[{ id: "sources", label: "Fuentes" }, { id: "downloads", label: "Descargas y datos" }, { id: "jellyfin", label: "Jellyfin" }, { id: "account", label: "AniList y +18" }]} />
      <div className="settings-pane">
        {tab === "sources" && <Sources />}
        {tab === "downloads" && (
          <>
          <DataSaverPanel />
          <TracksPanel />
          <div className="panel">
            <h3><Download size={18} /> Descargas</h3>
            <p className="hint">Las descargas van a su carpeta de importación (puede ser una carpeta compartida por Samba) y los .zip/.7z/.rar se descomprimen ahí mismo. Si además pone una carpeta de destino, lo descomprimido y los vídeos se llevan allí. Al terminar se pide a Jellyfin que escanee.</p>
            <FolderField label="Carpeta de importación (Samba)" placeholder={"\\\\PC\\importar  o  Z:\\importar"} value={s.importDir} onChange={(v) => settings.set({ importDir: v })} />
            <FolderField label="Carpeta de destino (opcional: déjela vacía si su servidor organiza solo)" placeholder={"\\\\PC\\media  o  D:\\Jellyfin"} value={s.libraryDir} onChange={(v) => settings.set({ libraryDir: v })} />
            <div className="toggle-row"><div>Dejar que JustSet lo ordene<small>Anime y H en Importar/JustWatch/&lt;Fuente&gt;/&lt;Serie&gt;/Episodio N, con portada y ficha. No descomprime, no mueve ni escanea: lo hace JustSet.</small></div><Switch on={s.justset} onChange={(v) => settings.set({ justset: v })} /></div>
            <div className="toggle-row"><div>Descomprimir automáticamente<small>ZIP y 7z integrados; RAR con 7-Zip</small></div><Switch on={s.extract} onChange={(v) => settings.set({ extract: v })} /></div>
            <div className="toggle-row"><div>Borrar el comprimido al terminar</div><Switch on={s.deleteArchive} onChange={(v) => settings.set({ deleteArchive: v })} /></div>
            <div className="toggle-row"><div>Mover vídeos sueltos a la biblioteca<small>Si no, se quedan en la carpeta de importación</small></div><Switch on={s.moveVideos} onChange={(v) => settings.set({ moveVideos: v })} /></div>
            <div className="field" style={{ marginTop: 10 }}><label>Ruta de 7-Zip (opcional)</label><input className="input" placeholder="C:\Program Files\7-Zip\7z.exe" value={s.sevenZip} onChange={(e) => settings.set({ sevenZip: e.target.value })} /></div>
          </div>
          </>
        )}
        {tab === "jellyfin" && (
          <>
          <div className="panel">
            <h3><Server size={18} /> Servidor Jellyfin</h3>
            <p className="hint">Para escanear la biblioteca al terminar una descarga y, si no tiene Jellyfin como fuente, para sincronizar con el iPhone.</p>
            <div className="row">
              <div className="field grow"><label>URL de Jellyfin</label><input className="input" placeholder="http://192.168.1.10:8096" value={s.jellyfinUrl} onChange={(e) => settings.set({ jellyfinUrl: e.target.value })} /></div>
              <div className="field grow"><label>Clave API</label><input className="input" type="password" value={s.jellyfinKey} onChange={(e) => settings.set({ jellyfinKey: e.target.value })} /></div>
            </div>
            <div className="row">
              <button className="btn" onClick={() => jellyfinTest(s.jellyfinUrl, s.jellyfinKey).then((i) => setJf(`✓ ${i.ServerName} (Jellyfin ${i.Version})`)).catch((e) => setJf(`✗ ${errText(e)}`))}>Probar conexión</button>
              <span className={jf.startsWith("✓") ? "ok" : "err"}>{jf}</span>
            </div>
            <p className="hint" style={{ marginTop: 10 }}>La clave se crea en Jellyfin → Panel de control → Claves API.</p>
          </div>
            <SyncPanel />
            <SplashPanel />
          </>
        )}
        {tab === "account" && (
          <>
          <div className="panel">
            <h3><Sparkles size={18} /> AniList</h3>
            <p className="hint">
              Cree un cliente en <button className="link" onClick={() => openExternal("https://anilist.co/settings/developer")}>anilist.co/settings/developer</button> con la URL de redirección <code>https://anilist.co/api/v2/oauth/pin</code> y pegue aquí su Client ID.
            </p>
            <div className="row">
              <input className="input grow" placeholder="Client ID" value={s.anilistClientId} onChange={(e) => settings.set({ anilistClientId: e.target.value.trim() })} />
              {s.anilistToken ? (
                <button className="btn danger" onClick={() => settings.set({ anilistToken: "" })}>Desconectar</button>
              ) : (
                <button className="btn primary" disabled={!s.anilistClientId} onClick={() => anilistLogin(s.anilistClientId).catch((e) => toast(errText(e), "err"))}>Conectar</button>
              )}
            </div>
            {s.anilistToken && <motion.p className="ok" initial={{ opacity: 0 }} animate={{ opacity: 1 }}>Conectado ✓</motion.p>}
            {!s.anilistToken && <AniListFromJellyfin />}
            <div className="toggle-row" style={{ marginTop: 8 }}><div>Marcar episodios automáticamente<small>Al ver el 85 % de un episodio de anime</small></div><Switch on={s.anilistAuto} onChange={(v) => settings.set({ anilistAuto: v })} /></div>
            <details style={{ marginTop: 8 }}>
              <summary className="muted" style={{ cursor: "pointer", fontSize: 13 }}>¿La ventana no devuelve el token? Pegarlo a mano</summary>
              <input className="input" style={{ width: "100%", marginTop: 8 }} placeholder="Token de acceso" onChange={(e) => e.target.value.length > 40 && settings.set({ anilistToken: e.target.value.trim() })} />
            </details>
          </div>
          <div className="panel">
            <h3><ShieldCheck size={18} /> Contenido +18</h3>
            <div className="toggle-row"><div>Mostrar H y JAV<small>En la barra lateral y en Inicio</small></div><Switch on={s.showH} onChange={(v) => settings.set({ showH: v })} /></div>
            <div className="toggle-row"><div>Extensiones +18<small>Mostrar extensiones marcadas como NSFW</small></div><Switch on={s.showNsfwExt} onChange={(v) => settings.set({ showNsfwExt: v })} /></div>
            <div className="field" style={{ marginTop: 10 }}>
              <label>PIN para H y JAV (vacío = sin PIN)</label>
              <input className="input" inputMode="numeric" maxLength={8} value={s.hPin} onChange={(e) => settings.set({ hPin: e.target.value.replace(/\D/g, "") })} />
            </div>
          </div>
          <div className="panel">
            <h3><Clapperboard size={18} /> Acerca de</h3>
            <p className="hint">Just-Play para escritorio · versión 0.1.0 · la misma app que en el iPhone.</p>
          </div>
          </>
        )}
      </div>
    </PageWrap>
  );
}

/** Sin sesión: la trae del otro equipo o del plugin Ani-Sync de Jellyfin. */
function AniListFromJellyfin() {
  const busy = syncBusy.use().busy;
  const note = syncState.use().alNote;
  const home = syncHome();
  return (
    <div style={{ marginTop: 10 }}>
      <button className="btn" disabled={busy || !home} onClick={() => void syncNow(true)}>
        <RefreshCw size={15} /> {busy ? "Buscando la sesión…" : "Traer la sesión del móvil o de Jellyfin"}
      </button>
      <p className="hint" style={{ marginTop: 6 }}>
        {!home ? "Añada su servidor Jellyfin en la pestaña Jellyfin para que la sesión llegue sola." : note || "Si ya inició sesión en el móvil o en el plugin Ani-Sync de Jellyfin, la sesión llega sola."}
      </p>
    </div>
  );
}

/** Ahorro de datos, uno solo para toda la app: automático con datos móviles, o a mano. */
function DataSaverPanel() {
  const mode = settings.use().dataSaver ?? "auto";
  const costly = network.use().costly;
  const on = mode === "on" || (mode === "auto" && costly);
  return (
    <div className="panel">
      <h3><Gauge size={18} /> Ahorro de datos</h3>
      <Tabs id="datasaver" value={mode} onChange={(v) => settings.set({ dataSaver: v as "auto" | "on" | "off" })}
        options={[{ id: "auto", label: "Automático" }, { id: "on", label: "Activado" }, { id: "off", label: "Desactivado" }]} />
      <p className={on ? "ok" : "muted"} style={{ marginTop: 8 }}>
        Ahora: {on ? (mode === "on" ? "activo" : "activo · datos móviles") : mode === "auto" ? "apagado · Wi-Fi o cable" : "apagado"}
      </p>
      <p className="hint">En automático se enciende al usar datos móviles (en el móvil) o con el ahorro de datos del sistema. Con él: vídeo de Jellyfin y HLS a unos 480p, música de Jellyfin a 128 kbps y manga de MangaDex en versión ligera. Los cambios valen desde el siguiente vídeo, canción o capítulo.</p>
    </div>
  );
}

const LANGS = [{ id: "", label: "Lo del vídeo" }, { id: "es", label: "Español" }, { id: "en", label: "Inglés" }, { id: "ja", label: "Japonés" }];

/** Subtítulos y audio preferidos (se recuerda lo último que elija en «Pistas» del reproductor). */
function TracksPanel() {
  const s = settings.use();
  return (
    <div className="panel">
      <h3><Clapperboard size={18} /> Subtítulos y audio</h3>
      <div className="field"><label>Subtítulos</label>
        <Tabs id="sublang" value={s.subLang ?? ""} onChange={(v) => settings.set({ subLang: v })} options={[...LANGS, { id: "off", label: "Sin subtítulos" }]} /></div>
      <div className="field" style={{ marginTop: 8 }}><label>Audio</label>
        <Tabs id="audiolang" value={s.audioLang ?? ""} onChange={(v) => settings.set({ audioLang: v })} options={LANGS.map((l) => (l.id ? l : { ...l, label: "El del vídeo" }))} /></div>
      <div className="field" style={{ marginTop: 8 }}><label>Tamaño de subtítulos</label>
        <Tabs id="subsize" value={String(s.subSize ?? 100)} onChange={(v) => settings.set({ subSize: Number(v) })}
          options={[{ id: "80", label: "Pequeño" }, { id: "100", label: "Normal" }, { id: "125", label: "Grande" }, { id: "150", label: "Muy grande" }]} /></div>
      <p className="hint">Se eligen solos en los vídeos con varias pistas (Jellyfin y HLS). Si cambia la pista en el botón «Pistas» del reproductor, se recuerda para la próxima vez.</p>
    </div>
  );
}
