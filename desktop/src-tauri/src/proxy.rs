//! Proxy local (127.0.0.1) para reproducir streams.
//!
//! La interfaz web no puede leer streams HLS/MP4 de servidores Xtream sin cabeceras CORS,
//! ni poner un Referer propio (lo necesitan Voe, StreamWish, etc.). Este proxy hace la
//! petición desde Rust, añade CORS y reescribe las listas .m3u8 para que cada segmento
//! también pase por aquí.
//!
//! Cada URL lleva `k=<clave>`, una clave al azar de cada arranque. Sin ella, cualquier web abierta en el
//! navegador podía usar el proxy (CORS `*`) para leer páginas del propio PC o de la red de casa.

use axum::{
    body::Body,
    extract::{Query, State},
    http::{HeaderMap, HeaderValue, Response, StatusCode},
    routing::get,
    Router,
};
use futures_util::TryStreamExt;
use serde::Deserialize;
use std::sync::Arc;

pub const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

#[derive(Clone)]
struct Ctx {
    client: reqwest::Client,
    port: u16,
    key: String,
}

#[derive(Deserialize)]
struct Params {
    /// Clave del proxy (ver arriba).
    k: Option<String>,
    u: String,
    r: Option<String>,
    /// Cabeceras extra en JSON ({"User-Agent": "...", "Cookie": "..."}).
    h: Option<String>,
}

/// 128 bits al azar sin dependencias nuevas: SipHash con las claves aleatorias que el sistema da a `RandomState`.
fn random_key() -> String {
    use std::hash::{BuildHasher, Hasher};
    let part = |salt: u64| {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u64(salt);
        h.write_u128(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0));
        h.finish()
    };
    format!("{:016x}{:016x}", part(1), part(2))
}

/// Arranca el proxy; devuelve su puerto y la clave que debe llevar cada URL.
pub async fn start() -> (u16, String) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("no se pudo abrir el proxy local");
    let port = listener.local_addr().unwrap().port();
    let client = reqwest::Client::builder()
        .user_agent(UA)
        .redirect(reqwest::redirect::Policy::limited(10))
        .build()
        .unwrap();
    let key = random_key();
    let ctx = Arc::new(Ctx { client, port, key: key.clone() });
    let app = Router::new().route("/p", get(handle)).with_state(ctx);
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    (port, key)
}

fn cors(builder: axum::http::response::Builder) -> axum::http::response::Builder {
    builder
        .header("Access-Control-Allow-Origin", "*")
        .header("Access-Control-Allow-Headers", "*")
        .header("Access-Control-Expose-Headers", "*")
}

fn proxied(port: u16, key: &str, target: &str, referer: Option<&str>, extra: Option<&str>) -> String {
    let mut s = format!(
        "http://127.0.0.1:{port}/p?k={key}&u={}",
        url::form_urlencoded::byte_serialize(target.as_bytes()).collect::<String>()
    );
    if let Some(r) = referer {
        s.push_str("&r=");
        s.push_str(&url::form_urlencoded::byte_serialize(r.as_bytes()).collect::<String>());
    }
    if let Some(h) = extra {
        s.push_str("&h=");
        s.push_str(&url::form_urlencoded::byte_serialize(h.as_bytes()).collect::<String>());
    }
    s
}

/// Reescribe una lista HLS para que todas sus URLs pasen por el proxy.
fn rewrite_m3u8(text: &str, base: &url::Url, port: u16, key: &str, referer: Option<&str>, extra: Option<&str>) -> String {
    let abs = |s: &str| base.join(s).map(|u| u.to_string()).unwrap_or_else(|_| s.to_string());
    let mut out = String::with_capacity(text.len() * 2);
    for line in text.lines() {
        let t = line.trim();
        if t.is_empty() {
            out.push('\n');
            continue;
        }
        if t.starts_with('#') {
            // URI="..." en EXT-X-KEY, EXT-X-MEDIA, EXT-X-MAP…
            if let Some(start) = t.find("URI=\"") {
                let rest = &t[start + 5..];
                if let Some(end) = rest.find('"') {
                    let uri = &rest[..end];
                    let new = proxied(port, key, &abs(uri), referer, extra);
                    out.push_str(&t[..start + 5]);
                    out.push_str(&new);
                    out.push_str(&rest[end..]);
                    out.push('\n');
                    continue;
                }
            }
            out.push_str(t);
        } else {
            out.push_str(&proxied(port, key, &abs(t), referer, extra));
        }
        out.push('\n');
    }
    out
}

async fn handle(
    State(ctx): State<Arc<Ctx>>,
    Query(p): Query<Params>,
    headers: HeaderMap,
) -> Response<Body> {
    if p.k.as_deref() != Some(ctx.key.as_str()) {
        return Response::builder().status(StatusCode::FORBIDDEN).body(Body::from("proxy: falta la clave")).unwrap();
    }
    let mut req = ctx.client.get(&p.u);
    if let Some(range) = headers.get("range") {
        req = req.header("Range", range.clone());
    }
    // Las imágenes van solo con Referer, como las pide un navegador: algunos servidores (MangaDex)
    // rechazan una imagen que llega con cabecera Origin.
    let is_image = url::Url::parse(&p.u)
        .map(|u| {
            let path = u.path().to_lowercase();
            [".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif"].iter().any(|e| path.ends_with(e))
        })
        .unwrap_or(false);
    if let Some(r) = &p.r {
        req = req.header("Referer", r.as_str());
        if !is_image {
            if let Ok(u) = url::Url::parse(r) {
                req = req.header("Origin", u.origin().ascii_serialization());
            }
        }
    }
    if let Some(h) = &p.h {
        if let Ok(map) = serde_json::from_str::<std::collections::HashMap<String, String>>(h) {
            for (k, v) in map {
                req = req.header(k, v);
            }
        }
    }
    let resp = match req.send().await {
        Ok(r) => r,
        Err(e) => {
            return cors(Response::builder())
                .status(StatusCode::BAD_GATEWAY)
                .body(Body::from(format!("proxy: {e}")))
                .unwrap()
        }
    };
    let status = resp.status();
    let final_url = resp.url().clone();
    let ctype = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_lowercase();
    let is_m3u8 = ctype.contains("mpegurl") || final_url.path().ends_with(".m3u8") || final_url.path().contains("/m3u8/");

    if is_m3u8 {
        let text = resp.text().await.unwrap_or_default();
        if text.trim_start().starts_with("#EXTM3U") {
            let body = rewrite_m3u8(&text, &final_url, ctx.port, &ctx.key, p.r.as_deref(), p.h.as_deref());
            return cors(Response::builder())
                .status(status.as_u16())
                .header("Content-Type", "application/vnd.apple.mpegurl")
                .body(Body::from(body))
                .unwrap();
        }
        return cors(Response::builder())
            .status(status.as_u16())
            .body(Body::from(text))
            .unwrap();
    }

    let mut builder = cors(Response::builder()).status(status.as_u16());
    for name in ["content-type", "content-length", "content-range", "accept-ranges", "last-modified", "etag"] {
        if let Some(v) = resp.headers().get(name) {
            if let Ok(v) = HeaderValue::from_bytes(v.as_bytes()) {
                builder = builder.header(name, v);
            }
        }
    }
    let stream = resp.bytes_stream().map_err(std::io::Error::other);
    builder.body(Body::from_stream(stream)).unwrap()
}
