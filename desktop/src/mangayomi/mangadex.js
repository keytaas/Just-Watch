const mangayomiSources = [{
  "name": "MangaDex",
  "lang": "es",
  "id": 720100,
  "baseUrl": "https://mangadex.org",
  "apiUrl": "https://api.mangadex.org",
  "iconUrl": "https://www.google.com/s2/favicons?sz=128&domain=mangadex.org",
  "typeSource": "single",
  "itemType": 0,
  "isNsfw": false,
  "version": "1.0.1",
  "pkgPath": "manga/mangadex.js"
}];

// MangaDex (api pública, sin cuenta). Igual que en la app del iPhone: español y, si no hay, inglés; sin +18.
const MD_API = "https://api.mangadex.org";
const MD_LANGS = ["es-la", "es", "en"];
const MD_RATINGS = ["safe", "suggestive"];

class DefaultExtension extends MProvider {
  async api(path, params) {
    const q = params.map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join("&");
    const res = await new Client().get(`${MD_API}/${path}${q ? "?" + q : ""}`, { "User-Agent": "Just-Play/0.1 (desktop)" });
    if (res.statusCode >= 400) throw new Error(`MangaDex respondió ${res.statusCode}`);
    return JSON.parse(res.body);
  }

  pick(obj, keys) {
    for (const k of keys) if (obj && obj[k]) return obj[k];
    return obj ? Object.values(obj).find(Boolean) : undefined;
  }

  item(d) {
    const a = d.attributes || {};
    const cover = (d.relationships || []).find((r) => r.type === "cover_art");
    const file = cover && cover.attributes && cover.attributes.fileName;
    return {
      name: this.pick(a.title, ["es-la", "es", "en", "ja-ro"]) || "Sin título",
      imageUrl: file ? `https://uploads.mangadex.org/covers/${d.id}/${file}.512.jpg` : "",
      link: d.id,
    };
  }

  async list(order, page, title) {
    const p = [["limit", "24"], ["offset", String((page - 1) * 24)], ["includes[]", "cover_art"], ...MD_LANGS.map((l) => ["availableTranslatedLanguage[]", l]), ...MD_RATINGS.map((r) => ["contentRating[]", r])];
    if (title) p.push(["title", title]);
    p.push([`order[${order}]`, "desc"]);
    const j = await this.api("manga", p);
    return { list: (j.data || []).map((d) => this.item(d)), hasNextPage: (j.offset || 0) + 24 < (j.total || 0) };
  }

  getPopular(page) { return this.list("followedCount", page); }
  getLatestUpdates(page) { return this.list("latestUploadedChapter", page); }
  search(query, page, filters) { return this.list("relevance", page, query); }

  async getDetail(url) {
    const id = url.replace(/^.*\/title\//, "").split("/")[0];
    const d = (await this.api(`manga/${id}`, [["includes[]", "cover_art"], ["includes[]", "author"]])).data;
    const a = d.attributes || {};
    const author = (d.relationships || []).find((r) => r.type === "author");
    const genre = (a.tags || []).map((t) => this.pick(t.attributes && t.attributes.name, ["en"])).filter(Boolean);
    // Capítulos: uno por número, en el idioma preferido.
    const all = [];
    for (let offset = 0; offset < 5000; offset += 500) {
      const p = [["limit", "500"], ["offset", String(offset)], ["order[chapter]", "desc"], ["includes[]", "scanlation_group"], ["includeExternalUrl", "0"], ...MD_LANGS.map((l) => ["translatedLanguage[]", l]), ...MD_RATINGS.map((r) => ["contentRating[]", r])];
      const f = await this.api(`manga/${id}/feed`, p);
      all.push(...(f.data || []));
      if (!f.data || !f.data.length || offset + 500 >= (f.total || 0)) break;
    }
    const best = new Map();
    for (const c of all) {
      const ca = c.attributes || {};
      if (!ca.pages) continue;
      const key = ca.chapter || c.id;
      const cur = best.get(key);
      if (!cur || MD_LANGS.indexOf(ca.translatedLanguage) < MD_LANGS.indexOf(cur.attributes.translatedLanguage)) best.set(key, c);
    }
    const chapters = [...best.values()].map((c) => {
      const ca = c.attributes;
      const group = (c.relationships || []).find((r) => r.type === "scanlation_group");
      const lang = ca.translatedLanguage === "en" ? " (inglés)" : "";
      return {
        name: `${ca.volume ? `Vol. ${ca.volume} ` : ""}Cap. ${ca.chapter || "?"}${ca.title ? ` · ${ca.title}` : ""}${lang}`,
        url: c.id,
        scanlator: group && group.attributes ? group.attributes.name : "",
        dateUpload: String(Date.parse(ca.publishAt || "") || ""),
      };
    });
    return {
      name: this.pick(a.title, ["es-la", "es", "en", "ja-ro"]),
      imageUrl: this.item(d).imageUrl,
      description: this.pick(a.description, ["es-la", "es", "en"]) || "",
      author: author && author.attributes ? author.attributes.name : "",
      genre,
      status: a.status === "completed" ? 1 : a.status === "ongoing" ? 0 : 5,
      link: `https://mangadex.org/title/${id}`,
      chapters,
    };
  }

  async getPageList(url) {
    const j = await this.api(`at-home/server/${url}`, []);
    // Con el ahorro de datos de la app, las imágenes ligeras de MangaDex.
    if (globalThis.__jwDataSaver && (j.chapter.dataSaver || []).length)
      return j.chapter.dataSaver.map((f) => `${j.baseUrl}/data-saver/${j.chapter.hash}/${f}`);
    return (j.chapter.data || []).map((f) => `${j.baseUrl}/data/${j.chapter.hash}/${f}`);
  }
}
