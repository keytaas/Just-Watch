//! YouTube Music: inicio de sesión en una ventana web dentro de la app y
//! llamadas autenticadas a InnerTube (historial, me gusta, biblioteca).

use sha1::{Digest, Sha1};
use std::{path::PathBuf, time::{SystemTime, UNIX_EPOCH}};
use tauri::{AppHandle, Manager};
#[cfg(desktop)]
use tauri::{webview::PageLoadEvent, Emitter, WebviewUrl, WebviewWindowBuilder};

const ORIGIN: &str = "https://music.youtube.com";
const LOGIN_URL: &str = "https://accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26next%3Dhttps%253A%252F%252Fmusic.youtube.com%252F";

#[cfg(target_os = "macos")]
const LOGIN_UA: Option<&str> = Some("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15");
#[cfg(not(target_os = "macos"))]
const LOGIN_UA: Option<&str> = None;

fn cookie_file(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir.join("ytmusic-session.txt"))
}

fn load_cookies(app: &AppHandle) -> Option<String> {
    std::fs::read_to_string(cookie_file(app).ok()?).ok().filter(|s| !s.trim().is_empty())
}

fn cookie_value(cookies: &str, name: &str) -> Option<String> {
    cookies.split(';').find_map(|kv| {
        let (k, v) = kv.trim().split_once('=')?;
        (k == name).then(|| v.to_string())
    })
}

fn sapisid_hash(cookies: &str) -> Option<String> {
    let sapisid = cookie_value(cookies, "SAPISID").or_else(|| cookie_value(cookies, "__Secure-3PAPISID"))?;
    let ts = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
    let mut h = Sha1::new();
    h.update(format!("{ts} {sapisid} {ORIGIN}"));
    Some(format!("SAPISIDHASH {ts}_{}", hex::encode(h.finalize())))
}

#[cfg(desktop)]
/// Lee las cookies de la ventana de login y las guarda si ya hay sesión.
async fn capture(app: &AppHandle) -> Result<bool, String> {
    let Some(win) = app.get_webview_window("ytm-login") else { return Ok(false) };
    let mut all = vec![];
    for u in [ORIGIN, "https://www.youtube.com", "https://accounts.google.com"] {
        if let Ok(list) = win.cookies_for_url(u.parse().unwrap()) {
            all.extend(list);
        }
    }
    if !all.iter().any(|c| c.name() == "SAPISID" || c.name() == "__Secure-3PAPISID") {
        return Ok(false);
    }
    let mut seen = std::collections::HashSet::new();
    let header = all
        .iter()
        .filter(|c| seen.insert(c.name().to_string()))
        .map(|c| format!("{}={}", c.name(), c.value()))
        .collect::<Vec<_>>()
        .join("; ");
    std::fs::write(cookie_file(app)?, header).map_err(|e| e.to_string())?;
    Ok(true)
}

#[cfg(desktop)]
#[tauri::command]
pub async fn ytm_login(app: AppHandle) -> Result<(), String> {
    if let Some(w) = app.get_webview_window("ytm-login") {
        let _ = w.set_focus();
        return Ok(());
    }
    let handle = app.clone();
    let mut b = WebviewWindowBuilder::new(&app, "ytm-login", WebviewUrl::External(LOGIN_URL.parse().unwrap()))
        .title("Iniciar sesión en YouTube Music")
        .inner_size(500.0, 760.0)
        .center()
        .on_page_load(move |win, payload| {
            if payload.event() != PageLoadEvent::Finished {
                return;
            }
            if payload.url().host_str() != Some("music.youtube.com") {
                return;
            }
            let app = handle.clone();
            tauri::async_runtime::spawn(async move {
                if let Ok(true) = capture(&app).await {
                    let _ = app.emit("ytm://logged-in", ());
                    let _ = win.close();
                }
            });
        });
    if let Some(ua) = LOGIN_UA {
        b = b.user_agent(ua);
    }
    b.build().map_err(|e| e.to_string())?;
    Ok(())
}

/// Por si Google no deja entrar en la ventana: pegar la cabecera Cookie a mano.
#[tauri::command]
pub fn ytm_set_cookies(app: AppHandle, cookies: String) -> Result<(), String> {
    if sapisid_hash(&cookies).is_none() {
        return Err("Faltan las cookies SAPISID / __Secure-3PAPISID".into());
    }
    std::fs::write(cookie_file(&app)?, cookies.trim()).map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn ytm_logout(app: AppHandle) -> Result<(), String> {
    let _ = std::fs::remove_file(cookie_file(&app)?);
    #[cfg(desktop)]
    logout_windows(&app);
    Ok(())
}

#[cfg(desktop)]
fn logout_windows(app: &AppHandle) {
    for label in ["ytm-login", "ytm-player"] {
        if let Some(w) = app.get_webview_window(label) {
            let _ = w.close();
        }
    }
    // Cierra la sesión de Google del almacén de la webview, en una ventana oculta.
    let w = WebviewWindowBuilder::new(app, "ytm-logout", WebviewUrl::External("https://accounts.google.com/Logout".parse().unwrap()))
        .visible(false)
        .on_page_load(|win, p| {
            if p.event() == PageLoadEvent::Finished {
                let _ = win.close();
            }
        })
        .build();
    let _ = w;
}

/// Abre la canción en una sola ventana «YouTube Music» de la app (misma sesión que el login).
/// La primera vez carga la web; después reutiliza esa ventana en vez de abrir el navegador cada vez.
/// La ventana no tiene permisos de la app (la capacidad `default` es solo de `main`).
#[cfg(desktop)]
#[tauri::command]
pub fn ytm_play(app: AppHandle, video_id: String) -> Result<(), String> {
    if video_id.is_empty() || video_id.len() > 32 || !video_id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_') {
        return Err("Id de canción no válido".into());
    }
    let url: tauri::Url = format!("{ORIGIN}/watch?v={video_id}").parse().map_err(|e: url::ParseError| e.to_string())?;
    if let Some(w) = app.get_webview_window("ytm-player") {
        w.navigate(url).map_err(|e| e.to_string())?;
        let _ = w.unminimize();
        let _ = w.show();
        let _ = w.set_focus();
        return Ok(());
    }
    let mut b = WebviewWindowBuilder::new(&app, "ytm-player", WebviewUrl::External(url))
        .title("YouTube Music")
        .inner_size(1000.0, 720.0)
        .center();
    if let Some(ua) = LOGIN_UA {
        b = b.user_agent(ua);
    }
    b.build().map_err(|e| e.to_string())?;
    Ok(())
}

#[tauri::command]
pub fn ytm_logged_in(app: AppHandle) -> bool {
    load_cookies(&app).is_some()
}

fn client_version() -> String {
    let days = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() / 86_400).unwrap_or(0) - 2;
    // Fecha civil a partir de días desde 1970 (algoritmo de Howard Hinnant).
    let z = days as i64 + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + if m <= 2 { 1 } else { 0 };
    format!("1.{y:04}{m:02}{d:02}.01.00")
}

/// Llamada genérica a InnerTube con la sesión guardada. Devuelve el JSON crudo;
/// la interfaz lo interpreta (igual que el parser de la app de iOS).
#[tauri::command]
pub async fn ytm_call(app: AppHandle, endpoint: String, body: serde_json::Value) -> Result<serde_json::Value, String> {
    let cookies = load_cookies(&app).ok_or("No hay sesión de YouTube Music")?;
    let auth = sapisid_hash(&cookies).ok_or("La sesión guardada no es válida")?;
    let mut payload = body;
    payload["context"] = serde_json::json!({
        "client": { "clientName": "WEB_REMIX", "clientVersion": client_version(), "hl": "es", "gl": "ES" },
        "user": {}
    });
    let r = reqwest::Client::new()
        .post(format!("{ORIGIN}/youtubei/v1/{endpoint}{}prettyPrint=false", if endpoint.contains('?') { "&" } else { "?" }))
        .header("Content-Type", "application/json")
        .header("Origin", ORIGIN)
        .header("X-Origin", ORIGIN)
        .header("Referer", format!("{ORIGIN}/"))
        .header("User-Agent", crate::proxy::UA)
        .header("Cookie", cookies)
        .header("Authorization", auth)
        .header("X-Goog-AuthUser", "0")
        .json(&payload)
        .send()
        .await
        .map_err(|e| e.to_string())?;
    let status = r.status();
    if status.as_u16() == 401 || status.as_u16() == 403 {
        return Err("La sesión de YouTube Music caducó. Vuelva a iniciar sesión.".into());
    }
    if !status.is_success() {
        return Err(format!("YouTube Music respondió {status}"));
    }
    r.json().await.map_err(|e| e.to_string())
}

/// En el móvil no hay ventanas extra: se pegan las cookies a mano y se escucha en el reproductor de la app.
#[cfg(mobile)]
#[tauri::command]
pub async fn ytm_login(app: AppHandle) -> Result<(), String> {
    let _ = app;
    Err("En el móvil pegue la cabecera Cookie de YouTube Music (Música › Cuenta).".into())
}

#[cfg(mobile)]
#[tauri::command]
pub fn ytm_play(app: AppHandle, video_id: String) -> Result<(), String> {
    let _ = (app, video_id);
    Err("En el móvil las canciones suenan en el reproductor de la app.".into())
}
