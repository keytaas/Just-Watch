# Just-Play para escritorio (Windows y Mac)

La misma app que en el iPhone, hecha con **Tauri 2** (Rust) y una interfaz React animada.
Un solo código genera el instalador de Windows (`.msi` / `.exe`) y el de Mac (`.dmg`).

## Qué trae

- **Anime, H, JAV, Películas, Series y TV en vivo** desde servidores Xtream Codes (incluido el servidor del ASUS) y listas M3U.
  Las categorías se reparten solas por su nombre, igual que en iOS. H y JAV se pueden ocultar o proteger con PIN.
- **Extensiones de Mangayomi** (JavaScript): se instalan desde cualquier repositorio (`anime_index.json` / `index.json`)
  y corren en un iframe aislado sin acceso a la app. Las extensiones escritas en Dart no son compatibles.
  Incluye el cliente HTTP, el lector de HTML, `SharedPreferences`, `unpackJs` y extractores de Voe, Dood, StreamWish,
  Filemoon, VidHide, Mp4Upload, YourUpload, StreamTape, Sendvid y Ok.ru.
- **Descargas** a la carpeta de importación (sirve una carpeta compartida por Samba, `\\PC\carpeta` o una unidad mapeada).
  Los `.zip`/`.7z` se descomprimen solos en la biblioteca de Jellyfin (`.rar` con 7-Zip), los vídeos sueltos se mueven allí
  y al terminar se llama a `POST /Library/Refresh` de Jellyfin.
- **AniList** con OAuth oficial: al ver el 85 % de un episodio de anime se marca en su lista.
- **YouTube Music** con inicio de sesión dentro de la app: historial, «Me gusta» y estadísticas de lo que escucha.
  Al tocar una canción se abre en una sola ventana «YouTube Music» de la app (misma sesión, reutilizada), no en el navegador.
- Reproductor con HLS, reanudación, atajos (espacio, ←/→, F, Esc) y proxy local para Referer y CORS.

## Configurar AniList

1. Entre en <https://anilist.co/settings/developer> → *Create New Client*.
2. Redirect URL: `https://anilist.co/api/v2/oauth/pin`.
3. Copie el *Client ID* en Ajustes → AniList y pulse *Conectar*.

## Obtener el instalador

Cada push que toca `desktop/` compila en GitHub Actions (Windows y macOS). En `main` se publica una prerelease
`desktop-build-N` con los instaladores; en otras ramas quedan como artefactos del workflow.
La app no está firmada: en Mac, la primera vez haga clic derecho → *Abrir*.

## Desarrollo

```bash
cd desktop
npm install
npm run tauri dev
```
