//! Cliente HTTP para las extensiones de Mangayomi (sin CORS y con cualquier cabecera).

use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Deserialize)]
pub struct ExtRequest {
    method: String,
    url: String,
    headers: Option<HashMap<String, String>>,
    body: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExtResponse {
    status_code: u16,
    body: String,
    headers: HashMap<String, String>,
    url: String,
}

#[tauri::command]
pub async fn ext_http(req: ExtRequest) -> Result<ExtResponse, String> {
    // Un solo cliente para todas las extensiones: así las cookies (CSRF, sesiones) se conservan.
    static CLIENT: std::sync::OnceLock<reqwest::Client> = std::sync::OnceLock::new();
    let client = CLIENT.get_or_init(|| {
        reqwest::Client::builder()
            .user_agent(crate::proxy::UA)
            .cookie_store(true)
            .timeout(std::time::Duration::from_secs(30))
            .build()
            .expect("cliente HTTP")
    });
    let method = reqwest::Method::from_bytes(req.method.to_uppercase().as_bytes()).map_err(|e| e.to_string())?;
    let mut r = client.request(method, &req.url);
    for (k, v) in req.headers.unwrap_or_default() {
        r = r.header(k, v);
    }
    if let Some(b) = req.body {
        r = r.body(b);
    }
    let resp = r.send().await.map_err(|e| e.to_string())?;
    let status_code = resp.status().as_u16();
    let url = resp.url().to_string();
    let headers = resp
        .headers()
        .iter()
        .map(|(k, v)| (k.to_string(), v.to_str().unwrap_or("").to_string()))
        .collect();
    let body = resp.text().await.map_err(|e| e.to_string())?;
    Ok(ExtResponse { status_code, body, headers, url })
}
