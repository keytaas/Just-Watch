import { library, settings, uid } from "./store";
import { ui } from "./ui";
import type { Item } from "./catalog";

/** Algo guardado en favoritos o en una lista. */
export interface SavedRef {
  key: string;
  title: string;
  poster?: string;
  /** "item" = Xtream/M3U, "ext" = extensión (integrada o instalada). */
  type: "item" | "ext";
  nsfw?: boolean;
  item?: Item;
  ext?: { extId: string; link: string; name: string; imageUrl?: string };
}

export interface UserList { id: string; name: string; entries: SavedRef[]; created: number }

export const itemRef = (item: Item, nsfw = false): SavedRef => ({
  key: `${item.sourceId}:${item.kind}:${item.id}`,
  title: item.name,
  poster: item.poster,
  type: "item",
  nsfw,
  item,
});

export const extRef = (extId: string, link: string, name: string, imageUrl?: string, nsfw = false): SavedRef => ({
  key: `ext:${extId}:${link}`,
  title: name,
  poster: imageUrl,
  type: "ext",
  nsfw,
  ext: { extId, link, name, imageUrl },
});

/** Abre la ficha correcta de una entrada guardada. */
export function openRef(r: SavedRef) {
  if (r.type === "ext" && r.ext) ui.set({ overlay: { kind: "ext", ...r.ext } });
  else if (r.item) ui.set({ overlay: { kind: "item", item: r.item } });
}

/** Si se debe ocultar (H/JAV apagado o bloqueado con PIN). */
export function hiddenRef(r: SavedRef) {
  if (!r.nsfw) return false;
  const s = settings.get();
  return !s.showH || (!!s.hPin && !ui.get().hUnlocked);
}

const lists = () => library.get().lists ?? [];

export function createList(name: string, first?: SavedRef) {
  const l: UserList = { id: uid(), name, entries: first ? [first] : [], created: Date.now() };
  library.set({ lists: [l, ...lists()] });
  return l.id;
}
export const renameList = (id: string, name: string) => library.set({ lists: lists().map((l) => (l.id === id ? { ...l, name } : l)) });
export const deleteList = (id: string) => library.set({ lists: lists().filter((l) => l.id !== id) });
export const setEntries = (id: string, entries: SavedRef[]) => library.set({ lists: lists().map((l) => (l.id === id ? { ...l, entries } : l)) });
export const inList = (l: UserList, key: string) => l.entries.some((e) => e.key === key);
export function toggleInList(id: string, r: SavedRef) {
  library.set({
    lists: lists().map((l) => (l.id !== id ? l : { ...l, entries: inList(l, r.key) ? l.entries.filter((e) => e.key !== r.key) : [...l.entries, r] })),
  });
}

export function isFav(key: string) {
  return !!library.get().favorites[key];
}
export function toggleFav(r: SavedRef) {
  library.set((l) => {
    const f = { ...l.favorites };
    if (f[r.key]) delete f[r.key];
    else f[r.key] = { title: r.title, poster: r.poster, ref: r.item ?? r.ext, saved: r };
    return { favorites: f };
  });
}

/** Convierte un favorito (también los antiguos, que solo tenían `ref`) en SavedRef. */
export function favToRef(key: string, f: { title: string; poster?: string; ref: unknown; saved?: SavedRef }): SavedRef {
  return f.saved ?? { key, title: f.title, poster: f.poster, type: "item", item: f.ref as Item };
}
