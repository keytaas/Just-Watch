//! AniList: OAuth oficial (implicit grant) en una ventana dentro de la app.
//! En AniList → Settings → Developer, cree un cliente con la redirección
//! https://anilist.co/api/v2/oauth/pin y pegue su Client ID en Ajustes.

use tauri::AppHandle;
#[cfg(desktop)]
use tauri::{webview::PageLoadEvent, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

#[cfg(desktop)]
fn token_from(url: &url::Url) -> Option<String> {
    let frag = url.fragment()?;
    url::form_urlencoded::parse(frag.as_bytes())
        .find(|(k, _)| k == "access_token")
        .map(|(_, v)| v.to_string())
}

#[cfg(desktop)]
fn deliver(app: &AppHandle, token: String) {
    let _ = app.emit("anilist://token", token);
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(w) = app.get_webview_window("anilist-login") {
            let _ = w.close();
        }
    });
}

#[cfg(desktop)]
#[tauri::command]
pub async fn anilist_login(app: AppHandle, client_id: String) -> Result<(), String> {
    if let Some(w) = app.get_webview_window("anilist-login") {
        let _ = w.set_focus();
        return Ok(());
    }
    let url = format!(
        "https://anilist.co/api/v2/oauth/authorize?client_id={}&response_type=token",
        client_id.trim()
    );
    let nav_app = app.clone();
    let load_app = app.clone();
    WebviewWindowBuilder::new(&app, "anilist-login", WebviewUrl::External(url.parse().map_err(|e: url::ParseError| e.to_string())?))
        .title("Conectar con AniList")
        .inner_size(520.0, 720.0)
        .center()
        .on_navigation(move |u| {
            if let Some(t) = token_from(u) {
                deliver(&nav_app, t);
            }
            true
        })
        .on_page_load(move |_w, p| {
            if p.event() == PageLoadEvent::Finished {
                if let Some(t) = token_from(p.url()) {
                    deliver(&load_app, t);
                }
            }
        })
        .build()
        .map_err(|e| e.to_string())?;
    Ok(())
}

/// En el móvil no hay ventanas extra: la sesión llega por la sincronización de Jellyfin.
#[cfg(mobile)]
#[tauri::command]
pub async fn anilist_login(app: AppHandle, client_id: String) -> Result<(), String> {
    let _ = (app, client_id);
    Err("En el móvil la sesión de AniList llega desde el PC por la sincronización de Jellyfin (Ajustes › Jellyfin).".into())
}
