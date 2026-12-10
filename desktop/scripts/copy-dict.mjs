// Copia el diccionario de kuromoji (romaji de títulos japoneses) a public/ para servirlo en la app.
// Se renombra .dat.gz → .bin para que ningún servidor lo marque con Content-Encoding (lo descomprime la app).
import { copyFileSync, existsSync, mkdirSync, readdirSync } from "node:fs";
const from = "node_modules/@patdx/kuromoji/dict";
const to = "public/kuromoji";
if (!existsSync(to)) mkdirSync(to, { recursive: true });
for (const f of readdirSync(from)) if (f.endsWith(".dat.gz")) copyFileSync(`${from}/${f}`, `${to}/${f.replace(".dat.gz", ".bin")}`);
