import Foundation

// 打字日记：记录通过 CapsVoice 打出来的所有字（语音 + 拼音 + 英文），每台设备每天一个 Markdown 文件
//   本机：<App Group 或 Mac 的 Application Support>/journal/2026-12-11.md
//   服务器：<WebDAV 文件夹>/journal/<设备名>/2026/12/2026-12-11.md（每台设备只写自己的文件夹，互不覆盖）
// 上传：iPhone 一天一次（键盘收起或打开主 App 时检查），Mac 一周一次；都可以手动立即上传
// 每行一条：- 17:23 🎤 语音识别的文字 / - 17:24 ⌨️ 打字的文字
// 全部记录（密码框里 iOS 会强制换成系统键盘，所以记不到）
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
    // 结果写进 lastStatus，主 App 的「打字日记」页显示（键盘自动上传的结果也看得到）
    var lastStatus: String { d?.string(forKey: "journalStatus") ?? "还没上传过" }

    private func report(_ s: String, _ done: ((String) -> Void)?) {
        let line = "\(s)（\(Self.timeF.string(from: Date()))）"
        d?.set(line, forKey: "journalStatus")
        done?(line)
    }

    // every：距离上次成功上传至少隔多久（iPhone 一天，Mac 一周）；force 立即上传
    #if os(macOS)
    static let defaultEvery: TimeInterval = 7 * 86400
    #else
    static let defaultEvery: TimeInterval = 86400
    #endif

    func upload(force: Bool = false, every: TimeInterval = Journal.defaultEvery, done: ((String) -> Void)? = nil) {
        guard enabled else { done?("记录已关闭"); return }
        guard let dir else { done?("找不到日记文件夹"); return }
        guard let root = WebDAVSync.shared.rootURL else {
            done?("还没设置 WebDAV：请先到「WebDAV 同步」里填地址、用户名和密码"); return
        }
        guard !uploading else { done?("正在上传，请稍等"); return }
        let last = d?.double(forKey: "journalUploadAt") ?? 0
        if !force && Date().timeIntervalSince1970 - last < every { return }
        let uploaded = (d?.dictionary(forKey: "journalUploaded") as? [String: Double]) ?? [:]
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "md" }
        func mtime(_ f: URL) -> Double {
            (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        }
        let todo = files.filter { mtime($0) > (uploaded[$0.lastPathComponent] ?? 0) }
        guard !todo.isEmpty else {
            let at = last > 0 ? "上次上传 " + Self.timeF.string(from: Date(timeIntervalSince1970: last)) : "还没有记录"
            done?("没有新内容（\(at)）"); return
        }
        uploading = true
        let dev = device.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "device"
        Task {
            var ok = uploaded, count = 0, problem: String?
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
                let t = mtime(f)
                do {
                    let (_, resp) = try await URLSession.shared.upload(for: r, from: data)
                    let c = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200..<300).contains(c) { ok[name] = t; count += 1 }
                    else if c == 401 { problem = "用户名或密码不对（开了两步验证要用应用密码）" }
                    else if c == 404 || c == 409 { problem = "服务器上找不到这个文件夹，请检查 WebDAV 地址（HTTP \(c)）" }
                    else { problem = "服务器返回 HTTP \(c)" }
                } catch {
                    problem = "连不上服务器：\(error.localizedDescription)"
                }
                if problem != nil { break }
            }
            self.d?.set(ok, forKey: "journalUploaded")
            if count > 0 { self.d?.set(Date().timeIntervalSince1970, forKey: "journalUploadAt") }
            self.uploading = false
            if let problem {
                self.report("上传失败：\(problem)" + (count > 0 ? "（已传 \(count) 个）" : ""), done)
            } else {
                self.report("已上传 \(count) 个文件到 journal/\(self.device)/", done)
            }
        }
    }
}
