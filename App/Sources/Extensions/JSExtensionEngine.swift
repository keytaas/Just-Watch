import Foundation
import JavaScriptCore
import SwiftSoup

/// Ejecuta una extensión de Mangayomi (JavaScript) con JavaScriptCore.
/// Todo el trabajo con el JSContext ocurre en una cola propia; HTTP y HTML los pone Swift
/// (URLSession y SwiftSoup), igual que hace el iframe aislado de la app de escritorio.
final class JSExtensionEngine: @unchecked Sendable {
    enum Failure: LocalizedError {
        case load(String), js(String), badResult, blocked
        var errorDescription: String? {
            switch self {
            case .load(let m): "No se pudo cargar la extensión: \(m)"
            case .js(let m): m
            case .badResult: "La extensión devolvió algo inesperado."
            case .blocked: "Contenido bloqueado por el filtro de JustWatch."
            }
        }
    }

    let info: ExtensionInfo
    private let queue: DispatchQueue
    private var context: JSContext!
    private var nodes: [Int: Element] = [:]
    private var nextNode = 1
    private var running = 0
    private var loadError: String?

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpCookieStorage = .shared
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg)
    }()

    init(info: ExtensionInfo, runtime: String) throws {
        self.info = info
        self.queue = DispatchQueue(label: "jw.ext.\(info.id)")
        try queue.sync { try setUp(runtime: runtime) }
    }

    // MARK: - Arranque

    private func setUp(runtime: String) throws {
        guard let ctx = JSContext() else { throw Failure.load("JavaScriptCore no disponible") }
        ctx.name = info.name
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.loadError = exc?.toString()
        }

        let http: @convention(block) (String, JSValue, JSValue) -> Void = { [weak self] json, resolve, reject in
            self?.http(json, resolve: resolve, reject: reject)
        }
        let dom: @convention(block) (String, JSValue, JSValue) -> Any = { [weak self] op, a, b in
            self?.dom(op, a, b) ?? NSNull()
        }
        let prefKey = "ext.\(info.id)."
        let prefGet: @convention(block) (String) -> Any = { key in
            UserDefaults.standard.string(forKey: prefKey + key) ?? NSNull()
        }
        let prefSet: @convention(block) (String, String) -> Void = { key, value in
            UserDefaults.standard.set(value, forKey: prefKey + key)
        }
        let name = info.name
        let log: @convention(block) (String) -> Void = { print("[\(name)] \($0)") }

        ctx.setObject(http, forKeyedSubscript: "__jwHttp" as NSString)
        ctx.setObject(dom, forKeyedSubscript: "__jwDom" as NSString)
        ctx.setObject(prefGet, forKeyedSubscript: "__jwPrefGet" as NSString)
        ctx.setObject(prefSet, forKeyedSubscript: "__jwPrefSet" as NSString)
        ctx.setObject(log, forKeyedSubscript: "__jwLog" as NSString)

        let footer = "\nvar __jwSource = mangayomiSources[0]; var __jwInstance = new DefaultExtension();"
        ctx.evaluateScript(runtime + "\n" + info.code + footer)
        if let loadError { throw Failure.load(loadError) }
        context = ctx
    }

    // MARK: - Llamadas

    /// Llama a un método de la extensión y espera su promesa. Devuelve JSON ya decodificado.
    func call(_ method: String, _ args: [Any] = []) async throws -> Any {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Any, Error>) in
            queue.async { [self] in
                guard let ctx = context, let inst = ctx.objectForKeyedSubscript("__jwInstance") else {
                    cont.resume(throwing: Failure.load("sin instancia")); return
                }
                running += 1
                var finished = false
                let finish: (Result<Any, Error>) -> Void = { [self] r in
                    guard !finished else { return }
                    finished = true
                    running -= 1
                    if running == 0 { nodes.removeAll() }
                    cont.resume(with: r)
                }
                loadError = nil
                guard inst.hasProperty(method) else {
                    finish(.failure(Failure.js("La extensión no tiene \(method)"))); return
                }
                let value = inst.invokeMethod(method, withArguments: args)
                if let err = loadError {
                    finish(.failure(Failure.js(err))); return
                }
                let ok: @convention(block) (JSValue) -> Void = { v in
                    let json = ctx.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [v as Any])
                    guard let s = json?.toString(), s != "undefined", let data = s.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                        finish(.success(NSNull())); return
                    }
                    finish(.success(obj))
                }
                let fail: @convention(block) (JSValue) -> Void = { e in
                    let msg = e.objectForKeyedSubscript("message")?.toString()
                    finish(.failure(Failure.js((msg == nil || msg == "undefined") ? (e.toString() ?? "Error") : msg!)))
                }
                let promise = ctx.objectForKeyedSubscript("Promise").invokeMethod("resolve", withArguments: [value as Any])
                promise?.invokeMethod("then", withArguments: [JSValue(object: ok, in: ctx) as Any, JSValue(object: fail, in: ctx) as Any])
            }
        }
    }

    // MARK: - HTTP

    private func http(_ json: String, resolve: JSValue, reject: JSValue) {
        guard let data = json.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urlString = req["url"] as? String, let url = URL(string: urlString) ?? URL(string: urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            reject.call(withArguments: ["URL no válida"]); return
        }
        var r = URLRequest(url: url)
        r.httpMethod = (req["method"] as? String) ?? "GET"
        for (k, v) in (req["headers"] as? [String: String]) ?? [:] { r.setValue(v, forHTTPHeaderField: k) }
        if r.value(forHTTPHeaderField: "User-Agent") == nil {
            r.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        }
        if let body = req["body"] as? String { r.httpBody = body.data(using: .utf8) }
        Self.session.dataTask(with: r) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    reject.call(withArguments: [error.localizedDescription]); return
                }
                let http = response as? HTTPURLResponse
                var headers: [String: String] = [:]
                for (k, v) in http?.allHeaderFields ?? [:] { headers["\(k)".lowercased()] = "\(v)" }
                let body = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) } ?? ""
                let out: [String: Any] = ["statusCode": http?.statusCode ?? 0, "body": body, "headers": headers, "url": http?.url?.absoluteString ?? urlString]
                let json = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                resolve.call(withArguments: [json])
            }
        }.resume()
    }

    // MARK: - DOM (SwiftSoup)

    private func store(_ e: Element?) -> Int {
        guard let e else { return -1 }
        let id = nextNode
        nextNode += 1
        nodes[id] = e
        return id
    }

    private func dom(_ op: String, _ a: JSValue, _ b: JSValue) -> Any {
        if op == "parse" {
            return store(try? SwiftSoup.parse(a.toString() ?? ""))
        }
        guard let el = nodes[Int(a.toInt32())] else {
            return ["select", "children"].contains(op) ? [Int]() : (op == "hasAttr" ? false : (["text", "outer", "inner", "class", "tag", "attr"].contains(op) ? "" : -1))
        }
        let arg = b.isUndefined ? "" : (b.toString() ?? "")
        switch op {
        case "text": return (try? el.text()) ?? ""
        case "outer": return (try? el.outerHtml()) ?? ""
        case "inner": return (try? el.html()) ?? ""
        case "class": return (try? el.className()) ?? ""
        case "tag": return el.tagName()
        case "attr": return (try? el.attr(arg)) ?? ""
        case "hasAttr": return el.hasAttr(arg)
        case "select": return ((try? el.select(arg).array()) ?? []).map { store($0) }
        case "selectFirst": return store(try? el.select(arg).first())
        case "children": return el.children().array().map { store($0) }
        case "parent": return store(el.parent())
        case "prev": return store(try? el.previousElementSibling())
        case "next": return store(try? el.nextElementSibling())
        default: return NSNull()
        }
    }
}
