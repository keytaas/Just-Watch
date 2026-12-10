import { createStore, settings } from "./store";

/**
 * Ahorro de datos, uno solo para toda la app (como en el iPhone):
 * "auto" se enciende con datos móviles (en el APK) o con «Ahorro de datos» del sistema; "on" y "off" a mano.
 * Con él: vídeo a unos 480p, música de Jellyfin a 128 kbps y manga de MangaDex ligero. Las descargas no cambian.
 */
type Conn = { type?: string; effectiveType?: string; saveData?: boolean; addEventListener?: (e: string, f: () => void) => void };
const conn = (): Conn | undefined => (navigator as unknown as { connection?: Conn }).connection;

const costly = () => {
  const c = conn();
  return !!c && (c.type === "cellular" || !!c.saveData || c.effectiveType === "2g" || c.effectiveType === "slow-2g");
};

/** Estado de la red, para que la pantalla de Ajustes se actualice sola. */
export const network = createStore<{ costly: boolean }>("jw.network", { costly: costly() });
conn()?.addEventListener?.("change", () => network.set({ costly: costly() }));

export const dataSaverOn = () => {
  const m = settings.get().dataSaver ?? "auto";
  return m === "on" || (m === "auto" && network.get().costly);
};
