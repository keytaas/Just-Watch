// Nombres en romaji para títulos japoneses (canciones, artistas): kuromoji lee el kanji y wanakana pasa a letras.
// El diccionario (~18 MB) se carga solo la primera vez que aparece un título en japonés.
import { useEffect, useState } from "react";
import { toRomaji as kanaToRomaji } from "wanakana";

const JP = /[぀-ヿ㐀-鿿ｦ-ﾟ]/;
export const hasJapanese = (s?: string) => !!s && JP.test(s);

type Token = { surface_form: string; reading?: string; pos: string };
let tk: Promise<{ tokenize(s: string): Token[] }> | null = null;

/** Lee un archivo del diccionario; si llega aún comprimido (gzip), lo descomprime aquí. */
async function loadDict(url: string): Promise<ArrayBuffer> {
  const name = url.split("/").pop()!.replace(".dat.gz", ".bin");
  const res = await fetch(`/kuromoji/${name}`);
  if (!res.ok) throw new Error(`Diccionario ${name}: ${res.status}`);
  const buf = await res.arrayBuffer();
  const b = new Uint8Array(buf, 0, 2);
  if (b[0] !== 0x1f || b[1] !== 0x8b) return buf;
  return new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer();
}

function tokenizer() {
  if (!tk) {
    tk = import("@patdx/kuromoji").then((k) => new k.TokenizerBuilder({ loader: { loadArrayBuffer: loadDict } }).build() as any);
    tk.catch(() => { tk = null; });
  }
  return tk;
}

const PARTICLES: Record<string, string> = { は: "wa", へ: "e", を: "o" };
const cache = new Map<string, string>();

/** Romaji de un texto con japonés; el resto (inglés, números, signos) queda igual. */
export async function romaji(s: string): Promise<string> {
  if (!hasJapanese(s)) return s;
  const hit = cache.get(s);
  if (hit) return hit;
  const t = await tokenizer();
  let out = "";
  for (const tok of t.tokenize(s)) {
    const surf = tok.surface_form;
    let word: string;
    if (!JP.test(surf)) word = surf;
    else if (tok.pos === "助詞" && PARTICLES[surf] && out) word = PARTICLES[surf];
    else {
      const reading = tok.reading && tok.reading !== "*" ? tok.reading : surf;
      word = kanaToRomaji(reading);
      if (JP.test(word)) word = surf; // kanji sin lectura: se deja tal cual
      else if (tok.pos !== "助詞" && tok.pos !== "助動詞") word = word.charAt(0).toUpperCase() + word.slice(1);
    }
    const needsSpace = out && JP.test(surf) && tok.pos !== "助動詞" && !/[\s(（「『【\-~～]$/.test(out);
    out += (needsSpace ? " " : "") + word;
  }
  out = out.replace(/\s+/g, " ").trim();
  out = out.charAt(0).toUpperCase() + out.slice(1);
  cache.set(s, out);
  return out;
}

/** Romaji del texto si lleva japonés (o undefined mientras carga / si no hace falta). */
export function useRomaji(s?: string): string | undefined {
  const [r, setR] = useState<string | undefined>(() => (s ? cache.get(s) : undefined));
  useEffect(() => {
    if (!s || !hasJapanese(s)) { setR(undefined); return; }
    let alive = true;
    romaji(s).then((v) => alive && setR(v)).catch(() => alive && setR(undefined));
    return () => { alive = false; };
  }, [s]);
  return r;
}
