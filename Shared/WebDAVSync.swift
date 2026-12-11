import Foundation
import Combine
import Security

// 热词通过 WebDAV 增量同步（三方合并）
// 每台设备保存「上次同步时的内容」（base）。同步时：
//   本机新增 = 本机 − base，本机删除 = base − 本机
//   结果 = 远端内容 去掉本机删除的行 + 追加本机新增的行
// 上传带 If-Match（远端 ETag），别的设备刚好也在传时会被拦下（412），重新合并再传。
// Win11 的同步脚本用同样的规则，所以各设备之间不会互相覆盖。
final class WebDAVSync: ObservableObject {
    static let shared = WebDAVSync()
    @Published var status = "未同步"
    @Published var busy = false

    private var d: UserDefaults? { Hotwords.defaults }
    var folder: String {
        get { d?.string(forKey: "davURL") ?? "" }
        set { d?.set(newValue, forKey: "davURL") }
    }
    var user: String {
        get { d?.string(forKey: "davUser") ?? "" }
        set { d?.set(newValue, forKey: "davUser") }
    }
    var password: String {
        get { Keychain.get("davPassword") ?? "" }
        set { Keychain.set("davPassword", newValue) }
    }
    var configured: Bool { !folder.isEmpty && !user.isEmpty && !password.isEmpty }

    private var baseDir: URL? {
        guard let u = Hotwords.dir?.appendingPathComponent(".base", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func sync() {
        guard configured else { status = "请先填写 WebDAV 地址、用户名和密码"; return }
        guard !busy else { return }
        Journal.shared.upload(force: true)
        let fixed = Self.normalize(folder, user: user)
        if fixed != folder { folder = fixed }
        guard var root = URL(string: fixed.hasSuffix("/") ? fixed : fixed + "/"), root.scheme == "https" else {
            status = "地址要以 https:// 开头"; return
        }
        root = root.appendingPathComponent("", isDirectory: true)
        busy = true; status = "同步中…"
        Task {
            var notes: [String] = []
            do {
                try await mkcol(root)
                for name in Hotwords.files { notes.append(try await syncFile(name, root.appendingPathComponent(name))) }
                let f = DateFormatter(); f.dateFormat = "M月d日 HH:mm"
                let msg = "已同步（\(f.string(from: Date()))）" + notes.joined(separator: "；")
                await MainActor.run { self.status = msg; self.busy = false }
            } catch {
                await MainActor.run { self.status = "同步失败：\(error.localizedDescription)"; self.busy = false }
            }
        }
    }

    private func syncFile(_ name: String, _ url: URL) async throws -> String {
        for _ in 0..<3 {
            let local = Hotwords.read(name)
            let base = baseDir.flatMap { try? String(contentsOf: $0.appendingPathComponent(name), encoding: .utf8) } ?? ""
            let (remote, etag) = try await get(url)
            let merged = Self.merge(local: local, base: base, remote: remote ?? "")
            let added = Set(Hotwords.entries(merged)).subtracting(Hotwords.entries(local)).count
            let removed = Set(Hotwords.entries(local)).subtracting(Hotwords.entries(merged)).count
            if remote != merged {
                let code = try await put(url, merged, etag: etag, isNew: remote == nil)
                if code == 412 { continue }       // 别的设备刚传过，重来
                guard (200..<300).contains(code) else { throw err("上传 \(name) 失败（HTTP \(code)）") }
            }
            Hotwords.write(name, merged)
            if let b = baseDir { try? merged.write(to: b.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            let t = Hotwords.titles[name] ?? name
            return added + removed == 0 ? "\(t)无变化" : "\(t)收到 +\(added) −\(removed)"
        }
        throw err("\(name) 多次冲突，请稍后再试")
    }

    // 把 Nextcloud 网页地址换成 WebDAV 地址：
    //   https://host/apps/files/...?dir=/capsvoice  →  https://host/remote.php/dav/files/<用户>/capsvoice/
    static func normalize(_ raw: String, user: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.contains("/remote.php/"), let host = URL(string: s)?.host, !user.isEmpty else { return s }
        guard s.contains("/apps/files") || s.contains("/login") || s.contains("dir=") else { return s }
        var dir = ""
        let dec = s.removingPercentEncoding ?? s
        if let r = dec.range(of: "dir=") {
            dir = String(dec[r.upperBound...].prefix { $0 != "&" })
        }
        dir = dir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = dir.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        let u = user.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? user
        return "https://\(host)/remote.php/dav/files/\(u)/" + (path.isEmpty ? "" : path + "/")
    }

    // 三方合并（按行；注释行跟远端走）
    static func merge(local: String, base: String, remote: String) -> String {
        let L = Hotwords.entries(local), B = Set(Hotwords.entries(base))
        let Lset = Set(L)
        let deletedHere = B.subtracting(Lset)
        let addedHere = L.filter { !B.contains($0) }
        if remote.isEmpty { return local }
        var lines = remote.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        lines.removeAll { deletedHere.contains($0.trimmingCharacters(in: .whitespaces)) }
        let have = Set(Hotwords.entries(lines.joined(separator: "\n")))
        var seen = Set<String>()
        for a in addedHere where !have.contains(a) && seen.insert(a).inserted { lines.append(a) }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: WebDAV 请求
    func req(_ url: URL, _ method: String) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = method
        let tok = Data("\(user):\(password)".utf8).base64EncodedString()
        r.setValue("Basic \(tok)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func mkcol(_ url: URL) async throws {
        let (_, resp) = try await URLSession.shared.data(for: req(url, "MKCOL"))
        let c = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if c == 401 { throw err("用户名或密码不对（Nextcloud 开了两步验证的话，要用「应用密码」）") }
        // 201 新建；405 已存在；其他情况交给后面的读写去报错
    }

    private func get(_ url: URL) async throws -> (String?, String?) {
        let (data, resp) = try await URLSession.shared.data(for: req(url, "GET"))
        let h = resp as? HTTPURLResponse
        switch h?.statusCode ?? 0 {
        case 200: return (String(decoding: data, as: UTF8.self), h?.value(forHTTPHeaderField: "ETag"))
        case 404: return (nil, nil)
        case 401: throw err("用户名或密码不对（Nextcloud 开了两步验证的话，要用「应用密码」）")
        case let c: throw err("读取失败（HTTP \(c)）")
        }
    }

    private func put(_ url: URL, _ text: String, etag: String?, isNew: Bool) async throws -> Int {
        var r = req(url, "PUT")
        r.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let etag { r.setValue(etag, forHTTPHeaderField: "If-Match") } else if isNew { r.setValue("*", forHTTPHeaderField: "If-None-Match") }
        let (_, resp) = try await URLSession.shared.upload(for: r, from: Data(text.utf8))
        return (resp as? HTTPURLResponse)?.statusCode ?? 0
    }

    var rootURL: URL? {
        let f = Self.normalize(folder, user: user)
        guard configured, let u = URL(string: f.hasSuffix("/") ? f : f + "/"), u.scheme == "https" else { return nil }
        return u
    }

    private func err(_ s: String) -> NSError { NSError(domain: "dav", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}

// 密码只存在本机钥匙串
// 密码只存在本机钥匙串；iPhone 上放在 App Group 里，键盘上传日记时也能读到
enum Keychain {
    static var group: String? { Hotwords.dirOverride == nil && !Hotwords.groupID().isEmpty ? Hotwords.groupID() : nil }
    private static func base(_ k: String, group g: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: k]
        if let g { q[kSecAttrAccessGroup as String] = g }
        return q
    }
    static func set(_ k: String, _ v: String) {
        SecItemDelete(base(k, group: group) as CFDictionary)
        SecItemDelete(base(k, group: nil) as CFDictionary)
        guard !v.isEmpty else { return }
        var a = base(k, group: group); a[kSecValueData as String] = Data(v.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(a as CFDictionary, nil)
    }
    private static func read(_ k: String, group g: String?) -> String? {
        var q = base(k, group: g)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func get(_ k: String) -> String? {
        if let v = read(k, group: group) { return v }
        // 旧版本存在 App 自己的钥匙串里：读到就搬进 App Group
        if group != nil, let v = read(k, group: nil) { set(k, v); return v }
        return nil
    }
}

extension WebDAVSync {
    // 打开 App 或改完热词时自动同步（没配置就跳过）
    func autoSync() { if configured { sync() } }
}
