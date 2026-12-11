import Foundation

// 打字日记：记录通过 CapsVoice 打出来的所有字（语音 + 拼音 + 英文），每台设备每天一个 Markdown 文件
//   本机：<App Group 或 Mac 的 Application Support>/journal/2026-12-11.md
//   服务器：<WebDAV 文件夹>/journal/<设备名>/2026/12/2026-12-11.md（每台设备只写自己的文件夹，互不覆盖）
// 每行一条：- 17:23 🎤 语音识别的文字 / - 17:24 ⌨️ 打字的文字
// 不记录：验证码、银行卡号、电话、纯数字键盘的输入（密码框系统本来就不让第三方键盘用）
final class Journal {
    static let shared = Journal()
    private var buf = ""
    private var bufStart: Date?
    private var uploading = false

    private var d: UserDefaults? { Hotwords.defaults }
    var enabled: Bool {
        get { d?.object(forKey: "journalOn") as? Bool ?? true }
        set { d?.set(newValue, forKey: "journalOn") }
    }
    var device: String {
        get { let s = d?.string(forKey: "deviceName") ?? ""; return s.isEmpty ? Self.defaultDevice : s }
        set { d?.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "deviceName") }
    }
    static var defaultDevice: String {
        #if os(macOS)
        return (Host.current().localizedName ?? "Mac").replacingOccurrences(of: " ", with: "-")
        #else
        return "iPhone"
        #endif
    }

    var dir: URL? {
        guard let hot = Hotwords.dir else { return nil }
        let u = hot.deletingLastPathComponent().appendingPathComponent("journal", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: 记录
    func typed(_ s: String) {
        guard enabled, !s.isEmpty else { return }
        if buf.isEmpty { bufStart = Date() }
        if s.contains("\n") {
            let parts = s.components(separatedBy: "\n")
            buf += parts[0]; flush()
            for p in parts.dropFirst() where !p.isEmpty { bufStart = Date(); buf += p }
        } else {
            buf += s
        }
        if buf.count > 2000 { flush() }
    }

    func backspace() { if !buf.isEmpty { buf.removeLast() } }

    func voice(_ s: String) {
        guard enabled else { return }
        flush()
        write("🎤", s, at: Date())
    }

    func flush() {
        let t = buf.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { write("⌨️", t, at: bufStart ?? Date()) }
        buf = ""; bufStart = nil
    }

    private static func fmt(_ f: String) -> DateFormatter { let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x }
    private static let dayF = fmt("yyyy-MM-dd"), timeF = fmt("HH:mm")

    private func write(_ tag: String, _ text: String, at t: Date) {
        guard let dir else { return }
        let day = Self.dayF.string(from: t)
        let u = dir.appendingPathComponent("\(day).md")
        let line = "- \(Self.timeF.string(from: t)) \(tag) " + text.replacingOccurrences(of: "\n", with: " ⏎ ") + "\n"
        if let h = try? FileHandle(forWritingTo: u) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? ("# \(day)（\(device)）\n\n" + line).write(to: u, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 上传（每台设备只覆盖自己的文件，所以直接 PUT 整个文件）
    func upload(force: Bool = false) {
        guard enabled, !uploading, let dir, let root = WebDAVSync.shared.rootURL else { return }
        let last = d?.double(forKey: "journalUploadAt") ?? 0
        if !force && Date().timeIntervalSince1970 - last < 300 { return }
        let done = (d?.dictionary(forKey: "journalUploaded") as? [String: Double]) ?? [:]
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "md" }
        let todo = files.filter { f in
            let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
            return m > (done[f.lastPathComponent] ?? 0)
        }
        guard !todo.isEmpty else { return }
        uploading = true
        let dev = device.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "device"
        Task {
            var ok = done
            for f in todo.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = f.lastPathComponent                 // 2026-12-11.md
                let y = String(name.prefix(4)), m = String(name.dropFirst(5).prefix(2))
                var folder = root
                for part in ["journal", dev, y, m] {
                    folder = folder.appendingPathComponent(part, isDirectory: true)
                    _ = try? await URLSession.shared.data(for: WebDAVSync.shared.req(folder, "MKCOL"))
                }
                guard let data = try? Data(contentsOf: f) else { continue }
                var r = WebDAVSync.shared.req(folder.appendingPathComponent(name), "PUT")
                r.setValue("text/markdown; charset=utf-8", forHTTPHeaderField: "Content-Type")
                let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                if let (_, resp) = try? await URLSession.shared.upload(for: r, from: data),
                   let c = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(c) {
                    ok[name] = mtime
                }
            }
            self.d?.set(ok, forKey: "journalUploaded")
            self.d?.set(Date().timeIntervalSince1970, forKey: "journalUploadAt")
            self.uploading = false
        }
    }
}
