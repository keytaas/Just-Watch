mod anilist;
mod downloads;
mod exthttp;
mod hls;
mod proxy;
mod ytmusic;

use tauri::Manager;

struct ProxyPort(u16);

#[tauri::command]
fn proxy_port(state: tauri::State<'_, ProxyPort>) -> u16 {
    state.0
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_http::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .manage(downloads::Downloads::default())
        .setup(|app| {
            let port = tauri::async_runtime::block_on(proxy::start());
            app.manage(ProxyPort(port));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            proxy_port,
            exthttp::ext_http,
            downloads::start_download,
            downloads::cancel_download,
            downloads::start_cbz,
            downloads::jellyfin_test,
            downloads::jellyfin_scan,
            downloads::check_folder,
            ytmusic::ytm_login,
            ytmusic::ytm_logout,
            ytmusic::ytm_logged_in,
            ytmusic::ytm_set_cookies,
            ytmusic::ytm_call,
            anilist::anilist_login,
        ])
        .run(tauri::generate_context!())
        .expect("error al iniciar JustWatch");
}
