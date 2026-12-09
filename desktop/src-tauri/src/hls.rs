//! Descarga de vídeos HLS (.m3u8): baja la lista, elige la mejor calidad, descarga los
//! segmentos (descifrando AES-128 si hace falta) y los une en un solo archivo.
//! Si hay ffmpeg en el equipo, el MPEG-TS se remuxa a .mp4 sin recodificar.

use aes::cipher::{block_padding::Pkcs7, BlockDecryptMut, KeyIvInit};
use futures_util::{stream, StreamExt};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
};
use tokio::io::AsyncWriteExt;

type Aes128CbcDec = cbc::Decryptor<aes::Aes128>;

/// Segmentos que se piden a la vez. Se escriben siempre en orden.
const PARALLEL: usize = 6;

#[derive(Debug, Clone, PartialEq)]
pub struct Key {
    pub uri: String,
    pub iv: Option<[u8; 16]>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Segment {
    pub url: String,
    pub seq: u64,
    pub key: Option<Key>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Media {
    pub init: Option<String>,
    pub segments: Vec<Segment>,
}

/// ¿Parece una lista HLS? Por la URL o por el contenido.
pub fn looks_like_url(url: &str) -> bool {
    let path = url.split(['?', '#']).next().unwrap_or("").to_lowercase();
    path.ends_with(".m3u8") || path.contains("/m3u8/") || path.ends_with("/m3u8")
}

pub fn is_playlist(bytes: &[u8]) -> bool {
    let b = bytes.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(bytes);
    let start = b.iter().position(|c| !c.is_ascii_whitespace()).unwrap_or(b.len());
    b[start..].starts_with(b"#EXTM3U")
}

fn resolve(base: &str, href: &str) -> String {
    url::Url::parse(base)
        .and_then(|b| b.join(href.trim()))
        .map(|u| u.to_string())
        .unwrap_or_else(|_| href.trim().to_string())
}

/// Atributos de una etiqueta: KEY=valor,KEY="valor, con comas".
fn attrs(s: &str) -> HashMap<String, String> {
    let mut out = HashMap::new();
    let mut rest = s;
    while !rest.is_empty() {
        let Some(eq) = rest.find('=') else { break };
        let key = rest[..eq].trim().trim_start_matches(',').trim().to_uppercase();
        rest = &rest[eq + 1..];
        let val;
        if let Some(r) = rest.strip_prefix('"') {
            let end = r.find('"').unwrap_or(r.len());
            val = r[..end].to_string();
            rest = r.get(end + 1..).unwrap_or("");
        } else {
            let end = rest.find(',').unwrap_or(rest.len());
            val = rest[..end].trim().to_string();
            rest = &rest[end..];
        }
        rest = rest.trim_start_matches(',');
        out.insert(key, val);
    }
    out
}

/// Si es una lista maestra, devuelve la variante de más ancho de banda.
pub fn best_variant(text: &str, base: &str) -> Option<String> {
    let mut best: Option<(u64, String)> = None;
    let mut pending: Option<u64> = None;
    for line in text.lines().map(str::trim) {
        if let Some(a) = line.strip_prefix("#EXT-X-STREAM-INF:") {
            let a = attrs(a);
            pending = Some(a.get("BANDWIDTH").or(a.get("AVERAGE-BANDWIDTH")).and_then(|b| b.parse().ok()).unwrap_or(0));
        } else if !line.is_empty() && !line.starts_with('#') {
            if let Some(bw) = pending.take() {
                if best.as_ref().map_or(true, |(b, _)| bw > *b) {
                    best = Some((bw, resolve(base, line)));
                }
            }
        }
    }
    best.map(|(_, u)| u)
}

fn parse_iv(s: &str) -> Option<[u8; 16]> {
    let h = s.trim().trim_start_matches("0x").trim_start_matches("0X");
    let bytes = hex::decode(format!("{h:0>32}")).ok()?;
    bytes.try_into().ok()
}

pub fn parse_media(text: &str, base: &str) -> Result<Media, String> {
    let mut m = Media::default();
    let mut seq: u64 = 0;
    let mut key: Option<Key> = None;
    for line in text.lines().map(str::trim) {
        if let Some(v) = line.strip_prefix("#EXT-X-MEDIA-SEQUENCE:") {
            seq = v.trim().parse().unwrap_or(0);
        } else if let Some(a) = line.strip_prefix("#EXT-X-KEY:") {
            let a = attrs(a);
            match a.get("METHOD").map(|s| s.to_uppercase()).as_deref() {
                None | Some("NONE") => key = None,
                Some("AES-128") => {
                    let uri = a.get("URI").ok_or("La clave AES-128 del vídeo no trae URI.")?;
                    key = Some(Key { uri: resolve(base, uri), iv: a.get("IV").and_then(|s| parse_iv(s)) });
                }
                Some(other) => return Err(format!("Este vídeo usa cifrado {other} (DRM) y no se puede descargar.")),
            }
        } else if let Some(a) = line.strip_prefix("#EXT-X-MAP:") {
            if let Some(uri) = attrs(a).get("URI") {
                m.init = Some(resolve(base, uri));
            }
        } else if !line.is_empty() && !line.starts_with('#') {
            m.segments.push(Segment { url: resolve(base, line), seq, key: key.clone() });
            seq += 1;
        }
    }
    if m.segments.is_empty() {
        return Err("La lista HLS no tiene segmentos.".into());
    }
    Ok(m)
}

fn decrypt(data: &[u8], key: &[u8], iv: [u8; 16]) -> Result<Vec<u8>, String> {
    let k: [u8; 16] = key.try_into().map_err(|_| "La clave AES del vídeo no mide 16 bytes.".to_string())?;
    Aes128CbcDec::new(&k.into(), &iv.into())
        .decrypt_padded_vec_mut::<Pkcs7>(data)
        .map_err(|_| "No se pudo descifrar un segmento del vídeo.".to_string())
}

fn seq_iv(seq: u64) -> [u8; 16] {
    let mut iv = [0u8; 16];
    iv[8..].copy_from_slice(&seq.to_be_bytes());
    iv
}

async fn get(client: &reqwest::Client, url: &str, referer: Option<&str>) -> Result<Vec<u8>, String> {
    let mut last = String::new();
    // Los CDN de HLS a veces cortan un segmento: tres intentos.
    for _ in 0..3 {
        let mut rq = client.get(url);
        if let Some(r) = referer {
            rq = rq.header("Referer", r);
        }
        match rq.send().await {
            Ok(r) if r.status().is_success() => match r.bytes().await {
                Ok(b) => return Ok(b.to_vec()),
                Err(e) => last = e.to_string(),
            },
            Ok(r) => last = format!("respondió {}", r.status()),
            Err(e) => last = e.to_string(),
        }
    }
    Err(format!("No se pudo bajar {url}: {last}"))
}

pub struct Outcome {
    pub path: PathBuf,
    pub bytes: u64,
}

/// Comprueba que el archivo final sea vídeo y no una lista, una página de error o texto.
pub fn validate_video(path: &Path) -> Result<(), String> {
    use std::io::Read;
    let mut head = [0u8; 512];
    let n = std::fs::File::open(path).and_then(|mut f| f.read(&mut head)).map_err(|e| e.to_string())?;
    let head = &head[..n];
    if n == 0 {
        return Err("El archivo descargado está vacío.".into());
    }
    if is_playlist(head) {
        return Err("Se descargó la lista HLS en vez del vídeo.".into());
    }
    let is_ts = head[0] == 0x47 && (n < 189 || head[188] == 0x47);
    let is_mp4 = n >= 8 && matches!(&head[4..8], b"ftyp" | b"styp" | b"moof" | b"mdat" | b"free" | b"wide" | b"moov");
    let is_mkv = head.starts_with(&[0x1A, 0x45, 0xDF, 0xA3]);
    let is_avi = head.starts_with(b"RIFF");
    let is_flv = head.starts_with(b"FLV");
    if is_ts || is_mp4 || is_mkv || is_avi || is_flv {
        return Ok(());
    }
    // Sin firma de vídeo conocida: si casi todo es texto, es una página o un error.
    let printable = head.iter().filter(|c| c.is_ascii_graphic() || c.is_ascii_whitespace()).count();
    if printable * 10 >= n * 9 {
        let snippet: String = String::from_utf8_lossy(&head[..n.min(80)]).chars().filter(|c| !c.is_control()).collect();
        return Err(format!("El servidor devolvió texto en vez de vídeo: «{}…»", snippet.trim()));
    }
    Ok(())
}

fn find_ffmpeg() -> Option<PathBuf> {
    for p in [
        r"C:\ffmpeg\bin\ffmpeg.exe",
        r"C:\Program Files\ffmpeg\bin\ffmpeg.exe",
        "/opt/homebrew/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
        "/usr/bin/ffmpeg",
    ] {
        if Path::new(p).exists() {
            return Some(p.into());
        }
    }
    let mut cmd = std::process::Command::new("ffmpeg");
    cmd.arg("-version");
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    cmd.output().ok().filter(|o| o.status.success()).map(|_| "ffmpeg".into())
}

/// MPEG-TS → MP4 sin recodificar. Devuelve false si no hay ffmpeg o falla.
fn remux_to_mp4(ts: &Path, mp4: &Path) -> bool {
    let Some(exe) = find_ffmpeg() else { return false };
    let mut cmd = std::process::Command::new(exe);
    cmd.args(["-y", "-loglevel", "error", "-i"]).arg(ts).args(["-map", "0", "-c", "copy", "-bsf:a", "aac_adtstoasc", "-f", "mp4"]).arg(mp4);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    let ok = cmd.output().map(|o| o.status.success()).unwrap_or(false);
    if !ok {
        let _ = std::fs::remove_file(mp4);
    }
    ok
}

/// Descarga el HLS de `url` (la lista ya descargada va en `first`) y lo deja en `target`
/// (o con extensión .ts si no hay ffmpeg y el vídeo es MPEG-TS). Escribe en `part` mientras baja.
pub async fn download<F: FnMut(u64, Option<u64>)>(
    client: &reqwest::Client,
    url: &str,
    first: Vec<u8>,
    referer: Option<&str>,
    target: &Path,
    part: &Path,
    cancel: &Arc<AtomicBool>,
    mut progress: F,
) -> Result<Option<Outcome>, String> {
    let mut playlist_url = url.to_string();
    let mut text = String::from_utf8_lossy(&first).to_string();
    for _ in 0..3 {
        match best_variant(&text, &playlist_url) {
            Some(v) => {
                text = String::from_utf8_lossy(&get(client, &v, referer).await?).to_string();
                playlist_url = v;
            }
            None => break,
        }
    }
    if text.contains("#EXT-X-STREAM-INF") {
        return Err("No se encontró la lista de segmentos del vídeo.".into());
    }
    let media = parse_media(&text, &playlist_url)?;
    let total_segs = media.segments.len() as u64;

    // Claves AES distintas que usa la lista (normalmente una sola).
    let mut keys: HashMap<String, Vec<u8>> = HashMap::new();
    for s in &media.segments {
        if let Some(k) = &s.key {
            if !keys.contains_key(&k.uri) {
                keys.insert(k.uri.clone(), get(client, &k.uri, referer).await?);
            }
        }
    }
    let keys = Arc::new(keys);

    let mut file = tokio::fs::File::create(part).await.map_err(|e| e.to_string())?;
    let mut written: u64 = 0;
    if let Some(init) = &media.init {
        let b = get(client, init, referer).await?;
        file.write_all(&b).await.map_err(|e| e.to_string())?;
        written += b.len() as u64;
    }

    let mut results = stream::iter(media.segments.clone().into_iter().map(|s| {
        let keys = keys.clone();
        async move {
            let data = get(client, &s.url, referer).await?;
            match &s.key {
                Some(k) => decrypt(&data, &keys[&k.uri], k.iv.unwrap_or_else(|| seq_iv(s.seq))),
                None => Ok(data),
            }
        }
    }))
    .buffered(PARALLEL);

    let mut done: u64 = 0;
    while let Some(r) = results.next().await {
        if cancel.load(Ordering::Relaxed) {
            drop(file);
            let _ = tokio::fs::remove_file(part).await;
            return Ok(None);
        }
        let data = r?;
        file.write_all(&data).await.map_err(|e| e.to_string())?;
        written += data.len() as u64;
        done += 1;
        // Tamaño total estimado por la media de lo bajado.
        progress(written, Some(written * total_segs / done.max(1)));
    }
    file.flush().await.map_err(|e| e.to_string())?;
    drop(file);
    validate_video(part).map_err(|e| {
        let _ = std::fs::remove_file(part);
        e
    })?;

    // fMP4 (con EXT-X-MAP) ya es MP4. MPEG-TS: a .mp4 con ffmpeg, o se queda como .ts.
    let is_ts = media.init.is_none();
    let wants_mp4 = target.extension().map_or(false, |e| e.eq_ignore_ascii_case("mp4"));
    let final_path = if is_ts && wants_mp4 {
        let tmp_mp4 = part.with_extension("remux.mp4");
        let (p, t) = (part.to_path_buf(), tmp_mp4.clone());
        let ok = tokio::task::spawn_blocking(move || remux_to_mp4(&p, &t)).await.unwrap_or(false);
        if ok {
            let _ = tokio::fs::remove_file(part).await;
            tokio::fs::rename(&tmp_mp4, target).await.map_err(|e| e.to_string())?;
            target.to_path_buf()
        } else {
            let ts = target.with_extension("ts");
            tokio::fs::rename(part, &ts).await.map_err(|e| e.to_string())?;
            ts
        }
    } else {
        tokio::fs::rename(part, target).await.map_err(|e| e.to_string())?;
        target.to_path_buf()
    };
    let bytes = std::fs::metadata(&final_path).map(|m| m.len()).unwrap_or(written);
    Ok(Some(Outcome { path: final_path, bytes }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn master_picks_best() {
        let m = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\nlow/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2400000,CODECS=\"avc1.4d401f,mp4a.40.2\"\nhigh/index.m3u8\n";
        assert_eq!(best_variant(m, "https://cdn.x/v/master.m3u8").unwrap(), "https://cdn.x/v/high/index.m3u8");
        assert!(best_variant("#EXTM3U\n#EXTINF:4,\na.ts\n", "https://x/").is_none());
    }

    #[test]
    fn media_with_key_and_map() {
        let t = "#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:7\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXT-X-KEY:METHOD=AES-128,URI=\"/k/1\",IV=0x01\n#EXTINF:4,\nseg0.m4s\n#EXT-X-KEY:METHOD=NONE\n#EXTINF:4,\nhttps://o.y/seg1.m4s?t=1\n";
        let m = parse_media(t, "https://cdn.x/a/b.m3u8").unwrap();
        assert_eq!(m.init.as_deref(), Some("https://cdn.x/a/init.mp4"));
        assert_eq!(m.segments.len(), 2);
        assert_eq!(m.segments[0].seq, 7);
        let k = m.segments[0].key.as_ref().unwrap();
        assert_eq!(k.uri, "https://cdn.x/k/1");
        assert_eq!(k.iv.unwrap()[15], 1);
        assert!(m.segments[1].key.is_none());
        assert_eq!(m.segments[1].url, "https://o.y/seg1.m4s?t=1");
    }

    #[test]
    fn detects_playlists_and_text() {
        assert!(looks_like_url("https://dotanborito.com/m3u8/0123456789abcdef0123456789abcdef"));
        assert!(looks_like_url("https://x/y/index.m3u8?t=1&x=.m3u8"));
        assert!(!looks_like_url("https://archive.org/download/a/b.mp4"));
        assert!(is_playlist(b"\xEF\xBB\xBF  #EXTM3U\n"));
        let dir = std::env::temp_dir().join(format!("jw-hls-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("a.mp4");
        std::fs::write(&p, b"#EXTM3U\n#EXTINF:4,\na.ts\n").unwrap();
        assert!(validate_video(&p).is_err());
        std::fs::write(&p, b"<html><body>403 Forbidden</body></html>").unwrap();
        assert!(validate_video(&p).is_err());
        let mut ts = vec![0u8; 376];
        ts[0] = 0x47;
        ts[188] = 0x47;
        std::fs::write(&p, &ts).unwrap();
        assert!(validate_video(&p).is_ok());
        let _ = std::fs::remove_dir_all(dir);
    }
}
