//! Descargas a la carpeta de importación (compartida por Samba), descompresión
//! en la biblioteca de Jellyfin y escaneo de la biblioteca por su API.

use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, State};
use tokio::io::AsyncWriteExt;

#[derive(Default)]
pub struct Downloads {
    cancel: Mutex<HashMap<String, Arc<AtomicBool>>>,
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct DownloadRequest {
    pub id: String,
    pub url: String,
    pub file_name: String,
    pub referer: Option<String>,
    /// Subcarpeta dentro de la biblioteca, p. ej. "Anime/Frieren".
    pub subfolder: Option<String>,
    /// Ficha de la serie para JustSet (cover.jpg + metadata.json junto a los episodios).
    pub meta: Option<SeriesMeta>,
    /// Carpeta (dentro de Importar) donde va la ficha: la de la serie, no la de la temporada.
    pub meta_subfolder: Option<String>,
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct SeriesMeta {
    pub name: String,
    pub image_url: Option<String>,
    pub description: Option<String>,
    #[serde(default)]
    pub genre: Vec<String>,
    pub image_referer: Option<String>,
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct ImportConfig {
    pub import_dir: String,
    pub library_dir: Option<String>,
    pub extract: bool,
    pub delete_archive: bool,
    pub move_videos: bool,
    pub seven_zip: Option<String>,
    pub jellyfin_url: Option<String>,
    pub jellyfin_key: Option<String>,
    /// "Dejar que JustSet lo ordene": se guarda en Importar/<subcarpeta>, sin descomprimir, mover ni escanear.
    #[serde(default)]
    pub justset: bool,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct Progress {
    id: String,
    stage: &'static str,
    received: u64,
    total: Option<u64>,
    speed: f64,
    message: Option<String>,
    path: Option<String>,
}

fn emit(app: &AppHandle, p: Progress) {
    let _ = app.emit("download://progress", p);
}

fn sanitize(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|c| if "<>:\"/\\|?*".contains(c) || c.is_control() { '_' } else { c })
        .collect();
    let t = cleaned.trim().trim_end_matches('.').to_string();
    if t.is_empty() { "descarga".into() } else { t }
}

fn archive_kind(path: &Path) -> Option<&'static str> {
    let n = path.file_name()?.to_string_lossy().to_lowercase();
    if n.ends_with(".zip") || n.ends_with(".cbz") {
        Some("zip")
    } else if n.ends_with(".7z") {
        Some("7z")
    } else if n.ends_with(".rar")
        || n.ends_with(".cbr")
        || n.ends_with(".tar")
        || n.ends_with(".tar.gz")
        || n.ends_with(".tgz")
        || n.ends_with(".tar.xz")
    {
        Some("external")
    } else {
        None
    }
}

fn find_seven_zip(custom: Option<&str>) -> Option<PathBuf> {
    let mut candidates: Vec<PathBuf> = vec![];
    if let Some(c) = custom.filter(|c| !c.trim().is_empty()) {
        candidates.push(c.into());
    }
    for p in [
        r"C:\Program Files\7-Zip\7z.exe",
        r"C:\Program Files (x86)\7-Zip\7z.exe",
        "/opt/homebrew/bin/7zz",
        "/opt/homebrew/bin/7z",
        "/usr/local/bin/7zz",
        "/usr/local/bin/7z",
        "/usr/bin/7z",
    ] {
        candidates.push(p.into());
    }
    if let Some(found) = candidates.into_iter().find(|p| p.exists()) {
        return Some(found);
    }
    for name in ["7z", "7zz", "unar"] {
        if std::process::Command::new(name).arg("--help").output().is_ok() {
            return Some(name.into());
        }
    }
    None
}

fn stem(path: &Path) -> String {
    let n = path.file_name().unwrap_or_default().to_string_lossy().to_string();
    let lower = n.to_lowercase();
    for ext in [".tar.gz", ".tar.xz", ".part1.rar", ".part01.rar", ".zip", ".cbz", ".7z", ".rar", ".cbr", ".tar", ".tgz"] {
        if lower.ends_with(ext) {
            return n[..n.len() - ext.len()].to_string();
        }
    }
    n
}

fn extract(archive: &Path, dest: &Path, seven_zip: Option<&str>) -> Result<(), String> {
    std::fs::create_dir_all(dest).map_err(|e| e.to_string())?;
    match archive_kind(archive) {
        Some("zip") => {
            let f = std::fs::File::open(archive).map_err(|e| e.to_string())?;
            let mut z = zip::ZipArchive::new(f).map_err(|e| e.to_string())?;
            z.extract(dest).map_err(|e| e.to_string())
        }
        Some("7z") if find_seven_zip(seven_zip).is_none() => {
            sevenz_rust2::decompress_file(archive, dest).map_err(|e| e.to_string())
        }
        _ => {
            let exe = find_seven_zip(seven_zip)
                .ok_or("Para RAR/TAR hace falta 7-Zip. Instálelo o indique su ruta en Ajustes.")?;
            let mut cmd = std::process::Command::new(&exe);
            if exe.to_string_lossy().ends_with("unar") {
                cmd.arg("-f").arg("-o").arg(dest).arg(archive);
            } else {
                cmd.arg("x").arg("-y").arg(format!("-o{}", dest.display())).arg(archive);
            }
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                cmd.creation_flags(0x0800_0000); // sin ventana de consola
            }
            let out = cmd.output().map_err(|e| e.to_string())?;
            if out.status.success() {
                Ok(())
            } else {
                Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
            }
        }
    }
}

/// Mueve un archivo; si están en discos distintos (Samba ↔ local) copia y borra.
fn move_file(from: &Path, to: &Path) -> Result<(), String> {
    if let Some(parent) = to.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    if std::fs::rename(from, to).is_ok() {
        return Ok(());
    }
    std::fs::copy(from, to).map_err(|e| e.to_string())?;
    std::fs::remove_file(from).map_err(|e| e.to_string())
}

/// cover.jpg y metadata.json en la carpeta de la serie, solo si aún no están.
async fn write_series_files(client: &reqwest::Client, dir: &Path, meta: &SeriesMeta) {
    let json = dir.join("metadata.json");
    if !json.exists() {
        let body = serde_json::json!({
            "name": meta.name,
            "imageUrl": meta.image_url.clone().unwrap_or_default(),
            "description": meta.description.clone().unwrap_or_default(),
            "genre": meta.genre,
        });
        if let Ok(text) = serde_json::to_string_pretty(&body) {
            let _ = tokio::fs::write(&json, text).await;
        }
    }
    let cover = dir.join("cover.jpg");
    if let Some(url) = meta.image_url.as_deref().filter(|u| u.starts_with("http")) {
        if !cover.exists() {
            let mut rq = client.get(url);
            if let Some(r) = &meta.image_referer {
                rq = rq.header("Referer", r);
            }
            if let Ok(resp) = rq.send().await {
                if resp.status().is_success() {
                    if let Ok(bytes) = resp.bytes().await {
                        if bytes.len() > 1000 {
                            let tmp = dir.join(".cover.jpg.part");
                            if tokio::fs::write(&tmp, &bytes).await.is_ok() {
                                let _ = tokio::fs::rename(&tmp, &cover).await;
                            }
                        }
                    }
                }
            }
        }
    }
}

pub async fn jellyfin_refresh(url: &str, key: &str) -> Result<(), String> {
    let base = url.trim_end_matches('/');
    let r = reqwest::Client::new()
        .post(format!("{base}/Library/Refresh"))
        .header("Authorization", format!("MediaBrowser Token=\"{key}\""))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if r.status().is_success() {
        Ok(())
    } else {
        Err(format!("Jellyfin respondió {}", r.status()))
    }
}

#[tauri::command]
pub async fn jellyfin_test(url: String, key: String) -> Result<serde_json::Value, String> {
    let base = url.trim_end_matches('/');
    let r = reqwest::Client::new()
        .get(format!("{base}/System/Info"))
        .header("Authorization", format!("MediaBrowser Token=\"{key}\""))
        .timeout(Duration::from_secs(8))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !r.status().is_success() {
        return Err(format!("Jellyfin respondió {}", r.status()));
    }
    r.json().await.map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn jellyfin_scan(url: String, key: String) -> Result<(), String> {
    jellyfin_refresh(&url, &key).await
}

#[tauri::command]
pub fn check_folder(path: String) -> Result<bool, String> {
    let p = Path::new(&path);
    if !p.is_dir() {
        return Ok(false);
    }
    let probe = p.join(".justwatch-test");
    std::fs::write(&probe, b"ok").map_err(|e| format!("Sin permiso de escritura: {e}"))?;
    let _ = std::fs::remove_file(probe);
    Ok(true)
}

#[tauri::command]
pub fn cancel_download(id: String, state: State<'_, Downloads>) {
    if let Some(flag) = state.cancel.lock().unwrap().get(&id) {
        flag.store(true, Ordering::Relaxed);
    }
}

#[tauri::command]
pub fn start_download(
    app: AppHandle,
    state: State<'_, Downloads>,
    req: DownloadRequest,
    cfg: ImportConfig,
) -> Result<(), String> {
    let flag = Arc::new(AtomicBool::new(false));
    state.cancel.lock().unwrap().insert(req.id.clone(), flag.clone());
    tauri::async_runtime::spawn(async move {
        let id = req.id.clone();
        if let Err(e) = run(&app, req, cfg, flag).await {
            emit(&app, Progress { id, stage: "error", received: 0, total: None, speed: 0.0, message: Some(e), path: None });
        }
    });
    Ok(())
}

async fn run(app: &AppHandle, req: DownloadRequest, cfg: ImportConfig, cancel: Arc<AtomicBool>) -> Result<(), String> {
    let id = req.id.clone();
    let import_dir = PathBuf::from(&cfg.import_dir);
    tokio::fs::create_dir_all(&import_dir)
        .await
        .map_err(|e| format!("No puedo abrir la carpeta de importación: {e}"))?;

    let client = reqwest::Client::builder().user_agent(crate::proxy::UA).build().map_err(|e| e.to_string())?;
    let mut rq = client.get(&req.url);
    if let Some(r) = &req.referer {
        rq = rq.header("Referer", r);
    }
    let resp = rq.send().await.map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("El servidor respondió {}", resp.status()));
    }
    let mut total = resp.content_length();
    let is_hls_type = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .map_or(false, |t| t.to_lowercase().contains("mpegurl"));
    let mut final_name = sanitize(&req.file_name);
    // Con JustSet la subcarpeta va dentro de Importar (JustWatch/<Fuente>/<Serie>).
    let mut write_dir = import_dir.clone();
    if cfg.justset {
        if let Some(sub) = req.subfolder.as_deref().filter(|s| !s.trim().is_empty()) {
            for piece in sub.split(['/', '\\']) {
                write_dir = write_dir.join(sanitize(piece));
            }
        }
        tokio::fs::create_dir_all(&write_dir).await.map_err(|e| e.to_string())?;
    }
    let mut target = write_dir.join(&final_name);
    // Oculto y con .part mientras baja: nadie (JustSet, Jellyfin) ve un archivo a medias.
    let part = write_dir.join(format!(".{final_name}.part"));

    let mut received: u64 = 0;
    let mut stream = resp.bytes_stream();
    let started = Instant::now();
    let mut last = Instant::now() - Duration::from_secs(1);

    // HLS: la respuesta es una lista .m3u8 (por tipo, por URL o por contenido) y hay que bajar sus segmentos.
    let first = match stream.next().await {
        Some(c) => c.map_err(|e| e.to_string())?.to_vec(),
        None => vec![],
    };
    if crate::hls::is_playlist(&first) || (is_hls_type && first.len() < 4096 && crate::hls::looks_like_url(&req.url)) {
        let mut playlist = first;
        while let Some(c) = stream.next().await {
            playlist.extend_from_slice(&c.map_err(|e| e.to_string())?);
        }
        if !crate::hls::is_playlist(&playlist) {
            return Err("El servidor dijo que era HLS pero no envió una lista válida.".into());
        }
        let (app2, id2) = (app.clone(), id.clone());
        let mut last_emit = Instant::now() - Duration::from_secs(1);
        let outcome = crate::hls::download(&client, &req.url, playlist, req.referer.as_deref(), &target, &part, &cancel, |got, est| {
            if last_emit.elapsed() > Duration::from_millis(300) {
                last_emit = Instant::now();
                let speed = got as f64 / started.elapsed().as_secs_f64().max(0.001);
                emit(&app2, Progress { id: id2.clone(), stage: "downloading", received: got, total: est, speed, message: None, path: None });
            }
        })
        .await?;
        let Some(out) = outcome else {
            emit(app, Progress { id, stage: "cancelled", received: 0, total: None, speed: 0.0, message: None, path: None });
            return Ok(());
        };
        received = out.bytes;
        total = Some(out.bytes);
        if out.path != target {
            final_name = out.path.file_name().unwrap_or_default().to_string_lossy().to_string();
            target = out.path;
        }
        return finish(app, &client, &req, &cfg, id, &import_dir, &write_dir, target, final_name, received, total).await;
    }

    let mut file = tokio::fs::File::create(&part).await.map_err(|e| e.to_string())?;
    file.write_all(&first).await.map_err(|e| e.to_string())?;
    received += first.len() as u64;
    while let Some(chunk) = stream.next().await {
        if cancel.load(Ordering::Relaxed) {
            drop(file);
            let _ = tokio::fs::remove_file(&part).await;
            emit(app, Progress { id, stage: "cancelled", received, total, speed: 0.0, message: None, path: None });
            return Ok(());
        }
        let chunk = chunk.map_err(|e| e.to_string())?;
        file.write_all(&chunk).await.map_err(|e| e.to_string())?;
        received += chunk.len() as u64;
        if last.elapsed() > Duration::from_millis(300) {
            last = Instant::now();
            let speed = received as f64 / started.elapsed().as_secs_f64().max(0.001);
            emit(app, Progress { id: id.clone(), stage: "downloading", received, total, speed, message: None, path: None });
        }
    }
    file.flush().await.map_err(|e| e.to_string())?;
    drop(file);
    // Un vídeo que resulta ser texto (lista, página de error) no se guarda.
    if is_video_name(&final_name) {
        if let Err(e) = crate::hls::validate_video(&part) {
            let _ = tokio::fs::remove_file(&part).await;
            return Err(e);
        }
    }
    tokio::fs::rename(&part, &target).await.map_err(|e| e.to_string())?;
    finish(app, &client, &req, &cfg, id, &import_dir, &write_dir, target, final_name, received, total).await
}

fn is_video_name(name: &str) -> bool {
    let n = name.to_lowercase();
    [".mp4", ".mkv", ".ts", ".m4v", ".mov", ".avi", ".webm", ".flv"].iter().any(|e| n.ends_with(e))
}

/// Lo que pasa cuando el archivo ya está en Importar: ficha de JustSet, o descomprimir/mover y escanear.
#[allow(clippy::too_many_arguments)]
async fn finish(
    app: &AppHandle,
    client: &reqwest::Client,
    req: &DownloadRequest,
    cfg: &ImportConfig,
    id: String,
    import_dir: &Path,
    write_dir: &Path,
    target: PathBuf,
    final_name: String,
    received: u64,
    total: Option<u64>,
) -> Result<(), String> {
    let import_dir = import_dir.to_path_buf();
    let write_dir = write_dir.to_path_buf();
    if cfg.justset {
        if let Some(meta) = &req.meta {
            let mut meta_dir = write_dir.clone();
            if let Some(sub) = req.meta_subfolder.as_deref().filter(|s| !s.trim().is_empty()) {
                meta_dir = import_dir.clone();
                for piece in sub.split(['/', '\\']) {
                    meta_dir = meta_dir.join(sanitize(piece));
                }
            }
            write_series_files(client, &meta_dir, meta).await;
        }
        emit(app, Progress {
            id,
            stage: "done",
            received,
            total,
            speed: 0.0,
            message: None,
            path: Some(target.to_string_lossy().to_string()),
        });
        return Ok(());
    }

    let library = cfg.library_dir.clone().filter(|s| !s.trim().is_empty()).map(PathBuf::from);
    let mut dest_base = library.clone().unwrap_or_else(|| import_dir.clone());
    if let Some(sub) = req.subfolder.as_deref().filter(|s| !s.trim().is_empty()) {
        for piece in sub.split(['/', '\\']) {
            dest_base = dest_base.join(sanitize(piece));
        }
    }

    let mut final_path = target.clone();
    if cfg.extract && archive_kind(&target).is_some() {
        emit(app, Progress { id: id.clone(), stage: "extracting", received, total, speed: 0.0, message: None, path: None });
        let dest = dest_base.join(sanitize(&stem(&target)));
        let (t, d, sz) = (target.clone(), dest.clone(), cfg.seven_zip.clone());
        tokio::task::spawn_blocking(move || extract(&t, &d, sz.as_deref()))
            .await
            .map_err(|e| e.to_string())??;
        if cfg.delete_archive {
            let _ = tokio::fs::remove_file(&target).await;
        }
        final_path = dest;
    } else if cfg.move_videos && library.is_some() {
        emit(app, Progress { id: id.clone(), stage: "moving", received, total, speed: 0.0, message: None, path: None });
        let dest = dest_base.join(&final_name);
        let (f, t) = (target.clone(), dest.clone());
        tokio::task::spawn_blocking(move || move_file(&f, &t))
            .await
            .map_err(|e| e.to_string())??;
        final_path = dest;
    }

    let mut message = None;
    if let (Some(url), Some(key)) = (cfg.jellyfin_url.as_deref(), cfg.jellyfin_key.as_deref()) {
        if !url.trim().is_empty() && !key.trim().is_empty() {
            emit(app, Progress { id: id.clone(), stage: "scanning", received, total, speed: 0.0, message: None, path: None });
            if let Err(e) = jellyfin_refresh(url, key).await {
                message = Some(format!("Descargado, pero el escaneo de Jellyfin falló: {e}"));
            }
        }
    }
    emit(app, Progress {
        id,
        stage: "done",
        received,
        total,
        speed: 0.0,
        message,
        path: Some(final_path.to_string_lossy().to_string()),
    });
    Ok(())
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct PageReq {
    pub url: String,
    #[serde(default)]
    pub headers: HashMap<String, String>,
}

#[derive(Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct CbzRequest {
    pub id: String,
    pub pages: Vec<PageReq>,
    pub file_name: String,
    /// Dentro de Importar, p. ej. "JustWatch/Manga/nhentai/<Título>".
    pub subfolder: String,
    pub meta: Option<SeriesMeta>,
    /// Para «Descargados» (leer sin internet): las páginas sueltas en una carpeta en vez de un .cbz.
    #[serde(default)]
    pub as_folder: bool,
}

/// Descarga las páginas de un capítulo y las guarda como .cbz (ZIP sin compresión) en Importar,
/// con nombre oculto ".<cap>.cbz.part" hasta terminar. JustSet lo descomprime en Manga/<Fuente>/<Título>/.
#[tauri::command]
pub fn start_cbz(app: AppHandle, state: State<'_, Downloads>, req: CbzRequest, import_dir: String) -> Result<(), String> {
    let flag = Arc::new(AtomicBool::new(false));
    state.cancel.lock().unwrap().insert(req.id.clone(), flag.clone());
    tauri::async_runtime::spawn(async move {
        let id = req.id.clone();
        if let Err(e) = run_cbz(&app, req, import_dir, flag).await {
            emit(&app, Progress { id, stage: "error", received: 0, total: None, speed: 0.0, message: Some(e), path: None });
        }
    });
    Ok(())
}

async fn run_cbz(app: &AppHandle, req: CbzRequest, import_dir: String, cancel: Arc<AtomicBool>) -> Result<(), String> {
    use std::io::Write;
    let id = req.id.clone();
    let mut dir = PathBuf::from(&import_dir);
    for piece in req.subfolder.split(['/', '\\']).filter(|p| !p.trim().is_empty()) {
        dir = dir.join(sanitize(piece));
    }
    tokio::fs::create_dir_all(&dir).await.map_err(|e| format!("No puedo abrir la carpeta de importación: {e}"))?;
    let client = reqwest::Client::builder().user_agent(crate::proxy::UA).build().map_err(|e| e.to_string())?;
    let total = req.pages.len() as u64;
    let mut files: Vec<(String, Vec<u8>)> = vec![];
    for (i, p) in req.pages.iter().enumerate() {
        if cancel.load(Ordering::Relaxed) {
            emit(app, Progress { id, stage: "cancelled", received: i as u64, total: Some(total), speed: 0.0, message: None, path: None });
            return Ok(());
        }
        let mut rq = client.get(&p.url);
        for (k, v) in &p.headers {
            rq = rq.header(k.as_str(), v.as_str());
        }
        let resp = rq.send().await.map_err(|e| e.to_string())?;
        if !resp.status().is_success() {
            return Err(format!("La página {} respondió {}", i + 1, resp.status()));
        }
        let bytes = resp.bytes().await.map_err(|e| e.to_string())?;
        let lower = p.url.split('?').next().unwrap_or("").to_lowercase();
        let ext = ["png", "webp", "gif", "avif", "jpeg"].into_iter().find(|e| lower.ends_with(&format!(".{e}"))).unwrap_or("jpg");
        files.push((format!("{:03}.{ext}", i + 1), bytes.to_vec()));
        emit(app, Progress { id: id.clone(), stage: "downloading", received: (i + 1) as u64, total: Some(total), speed: 0.0, message: None, path: None });
    }
    let name = sanitize(&req.file_name);
    if req.as_folder {
        let stem = name.trim_end_matches(".cbz").to_string();
        let target = dir.join(&stem);
        let part = dir.join(format!(".{stem}.part"));
        let _ = tokio::fs::remove_dir_all(&part).await;
        tokio::fs::create_dir_all(&part).await.map_err(|e| e.to_string())?;
        for (n, data) in files {
            tokio::fs::write(part.join(n), data).await.map_err(|e| e.to_string())?;
        }
        let _ = tokio::fs::remove_dir_all(&target).await;
        tokio::fs::rename(&part, &target).await.map_err(|e| e.to_string())?;
        if let Some(meta) = &req.meta {
            write_series_files(&client, &dir, meta).await;
        }
        emit(app, Progress { id, stage: "done", received: total, total: Some(total), speed: 0.0, message: None, path: Some(target.to_string_lossy().to_string()) });
        return Ok(());
    }
    let target = dir.join(&name);
    let part = dir.join(format!(".{name}.part"));
    let part2 = part.clone();
    tokio::task::spawn_blocking(move || -> Result<(), String> {
        let f = std::fs::File::create(&part2).map_err(|e| e.to_string())?;
        let mut z = zip::ZipWriter::new(f);
        let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        for (n, data) in files {
            z.start_file(n, opts).map_err(|e| e.to_string())?;
            z.write_all(&data).map_err(|e| e.to_string())?;
        }
        z.finish().map_err(|e| e.to_string())?;
        Ok(())
    })
    .await
    .map_err(|e| e.to_string())??;
    let _ = tokio::fs::remove_file(&target).await;
    tokio::fs::rename(&part, &target).await.map_err(|e| e.to_string())?;
    if let Some(meta) = &req.meta {
        write_series_files(&client, &dir, meta).await;
    }
    emit(app, Progress { id, stage: "done", received: total, total: Some(total), speed: 0.0, message: None, path: Some(target.to_string_lossy().to_string()) });
    Ok(())
}

// ---------- Descargados (en este equipo, para ver sin internet) ----------

fn offline_root(app: &AppHandle) -> Result<PathBuf, String> {
    use tauri::Manager;
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?.join("Offline");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

/// Solo rutas dentro de la carpeta de Descargados.
fn inside_offline(app: &AppHandle, path: &str) -> Result<PathBuf, String> {
    let root = offline_root(app)?.canonicalize().map_err(|e| e.to_string())?;
    let p = PathBuf::from(path).canonicalize().map_err(|e| e.to_string())?;
    if !p.starts_with(&root) || p == root {
        return Err("Ruta fuera de Descargados".into());
    }
    Ok(p)
}

#[tauri::command]
pub fn offline_dir(app: AppHandle) -> Result<String, String> {
    Ok(offline_root(&app)?.to_string_lossy().to_string())
}

/// Archivos de una carpeta de Descargados (las páginas de un capítulo), ordenados.
#[tauri::command]
pub fn offline_list(app: AppHandle, path: String) -> Result<Vec<String>, String> {
    let dir = inside_offline(&app, &path)?;
    let mut out: Vec<String> = std::fs::read_dir(&dir)
        .map_err(|e| e.to_string())?
        .filter_map(|e| e.ok())
        .filter(|e| e.path().is_file() && !e.file_name().to_string_lossy().starts_with('.'))
        .map(|e| e.path().to_string_lossy().to_string())
        .collect();
    out.sort();
    Ok(out)
}

/// Borra un capítulo, un episodio o una serie entera de Descargados.
#[tauri::command]
pub fn offline_remove(app: AppHandle, path: String) -> Result<(), String> {
    let p = inside_offline(&app, &path)?;
    if p.is_dir() { std::fs::remove_dir_all(&p) } else { std::fs::remove_file(&p) }.map_err(|e| e.to_string())
}

/// Tamaño en bytes (archivo o carpeta, un nivel).
#[tauri::command]
pub fn offline_size(app: AppHandle, path: String) -> Result<u64, String> {
    let p = inside_offline(&app, &path)?;
    if p.is_file() {
        return Ok(std::fs::metadata(&p).map(|m| m.len()).unwrap_or(0));
    }
    Ok(std::fs::read_dir(&p)
        .map_err(|e| e.to_string())?
        .filter_map(|e| e.ok())
        .filter_map(|e| e.metadata().ok())
        .map(|m| m.len())
        .sum())
}
