// Entorno de extensiones Mangayomi para anfitriones sin navegador (iOS con JavaScriptCore).
// El anfitrión define estas funciones nativas:
//   __jwHttp(peticionJSON, resolver, rechazar)   → resolver(respuestaJSON) o rechazar(mensaje)
//   __jwDom(operación, a, b)                     → árbol HTML nativo (SwiftSoup), por números de nodo
//   __jwPrefGet(clave) / __jwPrefSet(clave, valorJSON)
//   __jwLog(texto)
// Después de este archivo van _shared.js, el código de la extensión y:
//   var __jwSource = mangayomiSources[0]; var __jwInstance = new DefaultExtension();

// La app sabe pedir cada imagen de manga al llegar a ella: getPageList puede dar {url, lazy: true} (la página HTML)
// y la extensión define getImageUrl(url) -> imagen (texto o {url, headers}).
var JW_LAZY_PAGES = true;

var console = {
  log: function () { __jwLog(Array.prototype.map.call(arguments, String).join(" ")); },
  warn: function () { __jwLog("⚠ " + Array.prototype.map.call(arguments, String).join(" ")); },
  error: function () { __jwLog("✕ " + Array.prototype.map.call(arguments, String).join(" ")); },
};

(function () {
  var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=";
  if (typeof atob === "undefined") {
    globalThis.atob = function (input) {
      var str = String(input).replace(/[=\s]+$/, "").replace(/\s/g, "");
      var output = "";
      for (var bc = 0, bs = 0, buffer, idx = 0; (buffer = str.charAt(idx++)); ) {
        buffer = chars.indexOf(buffer);
        if (buffer === -1 || buffer === 64) continue;
        bs = bc % 4 ? bs * 64 + buffer : buffer;
        if (bc++ % 4) output += String.fromCharCode(255 & (bs >> ((-2 * bc) & 6)));
      }
      return output;
    };
  }
  if (typeof btoa === "undefined") {
    globalThis.btoa = function (input) {
      var str = String(input), output = "";
      for (var block, charCode, idx = 0, map = chars; str.charAt(idx | 0) || ((map = "="), idx % 1); output += map.charAt(63 & (block >> (8 - (idx % 1) * 8)))) {
        charCode = str.charCodeAt((idx += 3 / 4));
        block = (block << 8) | charCode;
      }
      return output;
    };
  }
})();

function __jwDef(name, fn) {
  Object.defineProperty(String.prototype, name, { value: fn, configurable: true, writable: true });
}
__jwDef("substringAfter", function (p) { var i = this.indexOf(p); return i < 0 ? String(this) : this.slice(i + p.length); });
__jwDef("substringAfterLast", function (p) { var i = this.lastIndexOf(p); return i < 0 ? String(this) : this.slice(i + p.length); });
__jwDef("substringBefore", function (p) { var i = this.indexOf(p); return i < 0 ? String(this) : this.slice(0, i); });
__jwDef("substringBeforeLast", function (p) { var i = this.lastIndexOf(p); return i < 0 ? String(this) : this.slice(0, i); });
__jwDef("substringBetween", function (a, b) { return this.substringAfter(a).substringBefore(b); });

// ---------------------------------------------------------------- HTTP
function __jwNormHeaders(h) {
  var out = {};
  if (h && typeof h === "object") for (var k in h) if (h[k] != null) out[k] = String(h[k]);
  return out;
}
class Client {
  constructor(opts) { this.opts = opts || {}; }
  _do(method, url, headers, body) {
    var req = JSON.stringify({ method: method, url: String(url), headers: __jwNormHeaders(headers), body: body == null ? null : typeof body === "string" ? body : JSON.stringify(body) });
    return new Promise(function (resolve, reject) {
      __jwHttp(req, function (json) {
        var r = JSON.parse(json);
        resolve({ body: r.body, statusCode: r.statusCode, headers: r.headers, request: { url: r.url, headers: __jwNormHeaders(headers) } });
      }, function (err) { reject(new Error(String(err))); });
    });
  }
  get(url, headers) { return this._do("GET", url, headers); }
  head(url, headers) { return this._do("HEAD", url, headers); }
  post(url, headers, body) { return this._do("POST", url, headers, body); }
  put(url, headers, body) { return this._do("PUT", url, headers, body); }
  patch(url, headers, body) { return this._do("PATCH", url, headers, body); }
  delete(url, headers, body) { return this._do("DELETE", url, headers, body); }
}

// ---------------------------------------------------------------- DOM (nativo)
function __jwWrap(h) { return h == null || h < 0 ? null : new MElement(h); }
class MElement {
  constructor(h) { this._h = h; }
  get text() { return __jwDom("text", this._h); }
  get outerHtml() { return __jwDom("outer", this._h); }
  get innerHtml() { return __jwDom("inner", this._h); }
  get className() { return __jwDom("class", this._h); }
  get localName() { return __jwDom("tag", this._h); }
  get getSrc() { return __jwDom("attr", this._h, "src"); }
  get getHref() { return __jwDom("attr", this._h, "href"); }
  get getDataSrc() { return __jwDom("attr", this._h, "data-src"); }
  get getImg() { var i = this.selectFirst("img"); return i ? i.attr("data-src") || i.attr("src") : ""; }
  get children() { return __jwDom("children", this._h).map(__jwWrap); }
  get parent() { return __jwWrap(__jwDom("parent", this._h)); }
  get previousElementSibling() { return __jwWrap(__jwDom("prev", this._h)); }
  get nextElementSibling() { return __jwWrap(__jwDom("next", this._h)); }
  attr(name) { return __jwDom("attr", this._h, name); }
  hasAttr(name) { return __jwDom("hasAttr", this._h, name); }
  select(sel) { return __jwDom("select", this._h, sel).map(__jwWrap); }
  selectFirst(sel) { return __jwWrap(__jwDom("selectFirst", this._h, sel)); }
  getElementsByClassName(c) { return this.select("." + c); }
  getElementsByTagName(t) { return this.select(t); }
  getElementById(id) { return this.selectFirst("#" + id); }
  xpath(x) { return []; }
  xpathFirst(x) { return ""; }
}
class Document extends MElement {
  constructor(html) { super(__jwDom("parse", String(html == null ? "" : html))); }
  get body() { return this.selectFirst("body"); }
  get head() { return this.selectFirst("head"); }
  get documentElement() { return this.selectFirst("html"); }
}
var Element = MElement;

// ---------------------------------------------------------------- Preferencias
function __jwPrefDefault(key) {
  try {
    var list = (globalThis.__jwInstance && __jwInstance.getSourcePreferences && __jwInstance.getSourcePreferences()) || [];
    var p = list.find(function (x) { return x.key === key; });
    if (!p) return null;
    if (p.listPreference) return p.listPreference.entryValues[p.listPreference.valueIndex || 0];
    if (p.switchPreferenceCompat) return p.switchPreferenceCompat.value;
    if (p.checkBoxPreference) return p.checkBoxPreference.value;
    if (p.multiSelectListPreference) return p.multiSelectListPreference.values;
    if (p.editTextPreference) return p.editTextPreference.value != null ? p.editTextPreference.value : p.editTextPreference.text;
  } catch (e) {}
  return null;
}
class SharedPreferences {
  get(key) { var v = __jwPrefGet(key); return v == null || v === "" ? __jwPrefDefault(key) : JSON.parse(v); }
  getString(key, d) { var v = this.get(key); return v == null ? d : v; }
  setString(key, v) { __jwPrefSet(key, JSON.stringify(v)); }
}

class MProvider {
  get source() { return globalThis.__jwSource; }
}

// ---------------------------------------------------------------- Utilidades
function unpackJs(packed) {
  try {
    var m = String(packed).match(/}\s*\('([\s\S]*)',\s*(\d+|\[\]),\s*(\d+),\s*'([\s\S]*?)'\.split\('\|'\)/);
    if (!m) return packed;
    var p = m[1], a = parseInt(m[2]) || 62, c = parseInt(m[3]), k = m[4].split("|");
    var e = function (n) { return (n < a ? "" : e(Math.floor(n / a))) + ((n = n % a) > 35 ? String.fromCharCode(n + 29) : n.toString(36)); };
    var dict = {};
    while (c--) dict[e(c)] = k[c] || e(c);
    return p.replace(/\b\w+\b/g, function (w) { return w in dict ? dict[w] : w; }).replace(/\\'/g, "'");
  } catch (err) { return packed; }
}
function unpackJsAndCombine(s) {
  var blocks = String(s).match(/eval\(function\(p,a,c,k,e,(?:r|d)\)[\s\S]*?\.split\('\|'\)[^)]*\)\)/g) || [];
  return blocks.map(unpackJs).join(" ");
}
function getUrlWithoutDomain(u) { var m = String(u).match(/^https?:\/\/[^/]+(.*)$/); return m ? m[1] || "/" : u; }
function parseDates(values) { return (values || []).map(function (v) { var t = Date.parse(v); return String(isNaN(t) ? Date.now() : t); }); }
function deobfuscateJsPassword(s) { return s; }

// ---------------------------------------------------------------- Extractores genéricos
var __JW_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
function __jwFetch(url, headers) { return new Client().get(url, Object.assign({ "User-Agent": __JW_UA }, headers || {})); }
function __jwOriginOf(u) { var m = String(u).match(/^(https?:\/\/[^/]+)/); return m ? m[1] : ""; }
function __jwVid(url, quality, headers) { return { url: url, originalUrl: url, quality: quality, headers: headers || {} }; }
async function __jwHls(m3u8, prefix, headers) {
  try {
    var r = await __jwFetch(m3u8, headers);
    var lines = r.body.split(/\r?\n/), out = [];
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/RESOLUTION=\d+x(\d+)/);
      if (m && lines[i + 1] && lines[i + 1].indexOf("#") !== 0) {
        var u = /^https?:/.test(lines[i + 1]) ? lines[i + 1] : m3u8.replace(/[^/]*$/, "") + lines[i + 1];
        out.push(__jwVid(u, prefix + " " + m[1] + "p", headers));
      }
    }
    return [__jwVid(m3u8, prefix + " Auto", headers)].concat(out);
  } catch (e) { return [__jwVid(m3u8, prefix + " Auto", headers)]; }
}
async function voeExtractor(url, prefix) {
  prefix = prefix || "Voe";
  try {
    var r = await __jwFetch(url);
    var redirect = r.body.match(/window\.location\.href\s*=\s*'([^']+)'/);
    if (redirect) r = await __jwFetch(redirect[1]);
    var hls = r.body.match(/'hls'\s*:\s*'([^']+)'/) || r.body.match(/"hls"\s*:\s*"([^"]+)"/);
    if (hls) return __jwHls(hls[1].indexOf("http") === 0 ? hls[1] : atob(hls[1]), prefix, {});
  } catch (e) {}
  return [];
}
async function doodExtractor(url, quality) {
  quality = quality || "Doodstream";
  try {
    var u = url.replace(/\/(d|e)\//, "/e/");
    var r = await __jwFetch(u);
    var host = __jwOriginOf(r.request.url || u);
    var pass = r.body.match(/\/pass_md5\/[^'"]+/);
    if (!pass) return [];
    var token = pass[0].split("/").pop();
    var base = (await __jwFetch(host + pass[0], { Referer: u })).body;
    var rnd = "", cs = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    for (var i = 0; i < 10; i++) rnd += cs[Math.floor(Math.random() * cs.length)];
    return [__jwVid(base + rnd + "?token=" + token + "&expiry=" + Date.now(), quality, { Referer: host + "/" })];
  } catch (e) { return []; }
}
async function __jwPacked(url, prefix) {
  try {
    var r = await __jwFetch(url);
    var body = r.body.indexOf("eval(function(p,a,c,k,e") >= 0 ? unpackJsAndCombine(r.body) || r.body : r.body;
    var m = body.match(/(?:file|src)\s*:\s*["']([^"']+\.m3u8[^"']*)["']/) || body.match(/["'](https?:[^"']+\.m3u8[^"']*)["']/);
    if (m) return __jwHls(m[1], prefix, { Referer: __jwOriginOf(url) + "/" });
  } catch (e) {}
  return [];
}
function streamWishExtractor(url, prefix) { return __jwPacked(url, prefix || "StreamWish"); }
function filemoonExtractor(url, prefix, suffix) { return __jwPacked(url, (prefix || "Filemoon") + (suffix || "")); }
function vidHideExtractor(url, prefix) { return __jwPacked(url, prefix || "VidHide"); }
async function mp4UploadExtractor(url, headers, prefix, suffix) {
  try {
    var r = await __jwFetch(url, headers);
    var m = r.body.match(/src:\s*"([^"]+\.mp4)"/) || r.body.match(/player\.src\("([^"]+)"/);
    if (m) return [__jwVid(m[1], (prefix || "") + "Mp4Upload" + (suffix || ""), { Referer: "https://www.mp4upload.com/" })];
  } catch (e) {}
  return [];
}
async function yourUploadExtractor(url, headers, name, prefix) {
  try {
    var r = await __jwFetch(url, Object.assign({ Referer: "https://www.yourupload.com/" }, headers || {}));
    var m = r.body.match(/file\s*:\s*'([^']+)'/);
    if (m) return [__jwVid(m[1], (prefix || "") + (name || "YourUpload"), { Referer: "https://www.yourupload.com/" })];
  } catch (e) {}
  return [];
}
async function streamTapeExtractor(url, quality) {
  try {
    var r = await __jwFetch(url);
    var m = r.body.match(/document\.getElementById\('robotlink'\)\.innerHTML = '([^']+)'\s*\+\s*\('([^']+)'\)\.substring\((\d+)\)/);
    if (m) return [__jwVid("https:" + m[1] + m[2].substring(Number(m[3])), quality || "StreamTape")];
  } catch (e) {}
  return [];
}
async function okruExtractor(url) {
  try {
    var r = await __jwFetch(url);
    var m = r.body.match(/data-options="([^"]+)"/);
    if (!m) return [];
    var opts = JSON.parse(m[1].replace(/&quot;/g, '"').replace(/&amp;/g, "&"));
    var meta = JSON.parse(opts.flashvars.metadata);
    if (meta.hlsManifestUrl) return __jwHls(meta.hlsManifestUrl, "Okru", {});
    return (meta.videos || []).map(function (v) { return __jwVid(v.url, "Okru " + v.name); });
  } catch (e) { return []; }
}
async function sendVidExtractor() { return []; }
async function gogoCdnExtractor() { return []; }
async function sibnetExtractor() { return []; }
async function myTvExtractor() { return []; }
async function vidBomExtractor() { return []; }
async function quarkVideosExtractor() { return []; }
async function ucVideosExtractor() { return []; }
async function streamlareExtractor() { return []; }
