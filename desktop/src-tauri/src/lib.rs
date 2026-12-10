mod anilist;
mod downloads;
mod exthttp;
mod hls;
mod proxy;
mod ytmusic;

use tauri::Manager;

struct Proxy {
    port: u16,
    key: String,
}

#[tauri::command]
fn proxy_port(state: tauri::State<'_, Proxy>) -> u16 {
    state.port
}

/// Clave que debe llevar cada URL del proxy local (ver proxy.rs).
#[tauri::command]
fn proxy_key(state: tauri::State<'_, Proxy>) -> String {
    state.key.clone()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_http::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_notification::init())
        .manage(downloads::Downloads::default())
        .setup(|app| {
            let (port, key) = tauri::async_runtime::block_on(proxy::start());
            app.manage(Proxy { port, key });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            proxy_port,
            proxy_key,
            exthttp::ext_http,
            downloads::start_download,
            downloads::cancel_download,
            downloads::start_cbz,
            downloads::jellyfin_test,
            downloads::jellyfin_scan,
            downloads::check_folder,
            downloads::offline_dir,
            downloads::offline_list,
            downloads::offline_remove,
            downloads::offline_size,
            ytmusic::ytm_login,
            ytmusic::ytm_logout,
            ytmusic::ytm_logged_in,
            ytmusic::ytm_set_cookies,
            ytmusic::ytm_call,
            ytmusic::ytm_play,
            anilist::anilist_login,
        ])
        .run(tauri::generate_context!())
        .expect("error al iniciar Just-Play");
}
