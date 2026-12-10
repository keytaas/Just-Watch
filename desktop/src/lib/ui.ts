import { createStore, type PlayRequest } from "./store";
import type { Item } from "./catalog";

export type Page =
  | { id: "home" }
  | { id: "section"; section: string }
  | { id: "extensions" }
  | { id: "ext"; extId: string }
  | { id: "downloads" }
  | { id: "music" }
  | { id: "anilist" }
  | { id: "lists" }
  | { id: "panel"; panel: "video" | "anime" | "manga" | "jav" | "hentai" | "hmanga" }
  | { id: "explore" }
  | { id: "search"; q?: string }
  | { id: "list"; listId: string }
  | { id: "settings" }
  | { id: "more" };

export interface Toast { id: number; text: string; kind?: "ok" | "err" }

type Overlay =
  | { kind: "item"; item: Item }
  | { kind: "ext"; extId: string; link: string; name: string; imageUrl?: string }
  | { kind: "reader"; extId: string; url: string; title: string; series?: string; chapter?: number }
  | { kind: "offreader"; title: string; chapter: string; path: string }
  | null;

export const ui = createStore<{ page: Page; player: PlayRequest | null; overlay: Overlay; toasts: Toast[]; hUnlocked: boolean }>("jw.ui.v1", {
  page: { id: "home" },
  player: null,
  overlay: null,
  toasts: [],
  hUnlocked: false,
});
// Al arrancar no se recuerda nada salvo la página.
ui.set({ player: null, overlay: null, toasts: [], hUnlocked: false });

let n = 0;
export function toast(text: string, kind?: Toast["kind"]) {
  const id = ++n;
  ui.set((s) => ({ toasts: [...s.toasts, { id, text, kind }] }));
  setTimeout(() => ui.set((s) => ({ toasts: s.toasts.filter((t) => t.id !== id) })), 4200);
}
export const go = (page: Page) => ui.set({ page });
export const play = (p: PlayRequest) => ui.set({ player: p });
export const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
