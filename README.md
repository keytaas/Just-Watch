# Just-Play

> La app se llama **Just-Play** (icono, ventanas, releases e instaladores). «JustWatch» queda solo en nombres internos
> (este repo, el proyecto de Xcode, los identificadores) y en las carpetas de descarga `Importar/JustWatch/…` que ordena
> JustSet: no cambiarlos, o se pierden los datos guardados y el importador de la ASUS deja de encontrar los archivos.

App iOS en SwiftUI para ver streaming desde tus propias fuentes, organizado en apartados: **Anime, H, Manga, Películas, Series, TV en vivo**.

## Qué hace ya

- **Xtream Codes**: login con servidor/usuario/contraseña, categorías de TV en vivo, películas y series, fichas con sinopsis, temporadas y episodios, búsqueda.
- **M3U**: listas por URL, agrupadas por `group-title`.
- Las categorías se reparten solas en los apartados por su nombre (anime, hentai, manga…) y se pueden mover a mano en *Ajustes → Organizar categorías*.
- **Manga** con MangaDex: populares, recientes, búsqueda, seguir títulos, capítulos en español/inglés y lector vertical (webtoon) o por páginas (también de derecha a izquierda) con zoom. Las fuentes de manga cumplen `MangaProvider` (`App/Sources/Manga/`).
- Sección **H** que se puede ocultar o proteger con Face ID.
- Continuar viendo, favoritos, Picture in Picture y AirPlay.
- Si un archivo no lo abre el reproductor de iOS (MKV, AVI…), ofrece abrirlo en VLC, Infuse u Outplayer.
- **Ahorro de datos** (`Services/DataSaver.swift`): se enciende solo con datos móviles o «Datos reducidos» de iOS, o siempre
  desde Ajustes. Vídeo a ~480p, música en calidad baja, manga ligero, portadas pequeñas y sin precargar las siguientes canciones.
- **Manga perezoso:** si una fuente da `{url, lazy: true}` en `getPageList`, la app pide cada imagen a su `getImageUrl` al llegar
  a ella, en vez de abrir todo el capítulo al elegirlo. Las fuentes lo saben por la variable `JW_LAZY_PAGES` del entorno.
- **Siguiente episodio y saltar opening** (iPhone y escritorio): al acabar un episodio empieza el siguiente tras 5 s, y en anime
  salen «Saltar opening/ending» con los tiempos de AniSkip (`AniList/AniSkip.swift`, `desktop/src/lib/nextup.ts`).
- **Sincronización iPhone ↔ PC por Jellyfin** (`Sync/SyncCenter.swift`, `desktop/src/lib/sync.ts`): «Continuar viendo» y
  «Mi lista» de Jellyfin, Xtream y las fuentes integradas se guardan en un documento de las preferencias de pantalla del
  usuario de Jellyfin (`DisplayPreferences/justwatch-sync`). Hace falta el mismo usuario de Jellyfin en los dos equipos.
  Gana lo más reciente (con la hora del servidor) y los enlaces de Jellyfin/Xtream los rehace cada equipo con su sesión.

## Música (antes JustListen)

La pestaña **Música** trae el reproductor de JustListen dentro de la misma app, para no gastar otro hueco de sideload:
inicio y búsqueda de YouTube Music, radio automática, biblioteca y listas, cola, temporizador, AirPlay,
insignia de calidad y audio espacial. El código está en `App/Sources/Music/`. Al empezar un vídeo, la música se pausa.
Sacar el enlace de audio de YouTube tarda unos segundos: `StreamResolver` guarda los enlaces en disco (Caches, solo texto,
máx. 300) hasta que caducan (~6 h) y prepara las 2 siguientes canciones en cuanto la actual tiene enlace (no con ahorro de datos).

## Escritorio (Windows y Mac)

En `desktop/` está la versión de escritorio con Tauri: Xtream/M3U, extensiones de Mangayomi, descargas a Samba que se
descomprimen en Jellyfin, AniList y YouTube Music. Ver [desktop/README.md](desktop/README.md).

## Fuentes

- Servidores propios: Xtream Codes, M3U, Jellyfin, add-ons de Stremio, WebDAV, Put.io y TorBox (protocolo `MediaSource`).
- **Extensiones** (formato JavaScript de Mangayomi): la app **no trae ninguna fuente dentro**. En *Ajustes › Extensiones*
  se pega la dirección de un repositorio de GitHub (puede ser privado) y un token de solo lectura; la app descarga las
  carpetas `anime/`, `jav/` y `manga/` (más `_shared.js`) y las mantiene al día. En `runtime/` está el entorno
  (Client, Document, extractores) que usan en iOS con JavaScriptCore; en escritorio corren en un iframe aislado.
- La app aplica siempre un filtro obligatorio que bloquea cualquier contenido sexual con menores, venga de la fuente que venga.

## Obtener el .ipa

Cada push compila en GitHub Actions (macOS) y publica `JustPlay.ipa` (sin firmar) en **Releases** como `build-N`, para descargarlo directo desde el iPhone.

Instálalo con Sideloadly, AltStore, SideStore o TrollStore, que lo firman con tu cuenta.

## Desarrollo local

```bash
brew install xcodegen
xcodegen generate
open JustWatch.xcodeproj
```
