import Foundation

// R0：最小的 librime 封装，用来验证引擎能否在键盘扩展里运行
final class RimeEngine {
    static let shared = RimeEngine()
    private var api: UnsafeMutablePointer<RimeApi>?
    private var session: RimeSessionId = 0
    private(set) var ready = false
    private(set) var userDir = ""
    private(set) var schema = ""

    // 主 App 里选的词库变了就切换
    func syncSchema() -> Bool {
        guard ready, let a = api else { return false }
        let want = UserDefaults(suiteName: groupID)?.string(forKey: "schema") ?? "rime_ice_base"
        guard want != schema else { return false }
        _ = a.pointee.select_schema(session, want)
        schema = want
        UserDefaults(suiteName: groupID)?.set(want, forKey: "schemaActive")
        return true
    }

    // 用户目录里的文件（用来确认学习功能：用户词典 rime_ice.userdb）
    func userFiles() -> String {
        guard let e = FileManager.default.enumerator(atPath: userDir) else { return "（读不到）" }
        var out: [String] = []
        while let f = e.nextObject() as? String {
            let full = userDir + "/" + f
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue { continue }
            let sz = (try? FileManager.default.attributesOfItem(atPath: full)[.size] as? Int) ?? 0
            out.append("\(f) \(sz)")
        }
        return out.sorted().joined(separator: "；")
    }
    var lastError = ""

    func setup() {
        guard !ready else { return }
        guard let a = rime_get_api() else { lastError = "rime_get_api 返回空"; return }
        api = a
        let shared = (Bundle.main.resourcePath ?? "") + "/RimeShared"
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
            ?? FileManager.default.temporaryDirectory
        let user = base.appendingPathComponent("rime").path
        try? FileManager.default.createDirectory(atPath: user, withIntermediateDirectories: true)
        // 雾凇的自定义短语、中英混合词是用户目录里的文本词库，第一次运行时从安装包复制过去
        let fm = FileManager.default
        for f in ["custom_phrase.txt", "en_dicts/cn_en.txt"] {
            let dst = user + "/" + f
            if !fm.fileExists(atPath: dst) {
                try? fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? fm.copyItem(atPath: shared + "/" + f, toPath: dst)
            }
        }
        userDir = user

        var t = RimeTraits()
        t.data_size = Int32(MemoryLayout<RimeTraits>.size - MemoryLayout<Int32>.size)
        t.shared_data_dir = UnsafePointer(strdup(shared))
        t.user_data_dir = UnsafePointer(strdup(user))
        t.prebuilt_data_dir = UnsafePointer(strdup(shared + "/build"))
        t.staging_dir = UnsafePointer(strdup(user + "/build"))
        t.distribution_name = UnsafePointer(strdup("CapsVoice"))
        t.distribution_code_name = UnsafePointer(strdup("capsvoice"))
        t.distribution_version = UnsafePointer(strdup("0.1"))
        t.app_name = UnsafePointer(strdup("rime.capsvoice"))
        a.pointee.setup(&t)
        a.pointee.initialize(&t)
        session = a.pointee.create_session()
        if session == 0 { lastError = "create_session 失败"; return }
        let want = UserDefaults(suiteName: groupID)?.string(forKey: "schema") ?? "rime_ice_base"
        if a.pointee.select_schema(session, want) == 0 { _ = a.pointee.select_schema(session, "rime_ice") }
        schema = want
        UserDefaults(suiteName: groupID)?.set(want, forKey: "schemaActive")
        ready = true
    }

    func process(_ code: Int32) {
        guard let a = api else { return }
        _ = a.pointee.process_key(session, code, 0)
    }

    func takeCommit() -> String? {
        guard let a = api else { return nil }
        var commit = RimeCommit()
        commit.data_size = Int32(MemoryLayout<RimeCommit>.size - MemoryLayout<Int32>.size)
        guard a.pointee.get_commit(session, &commit) != 0 else { return nil }
        defer { _ = a.pointee.free_commit(&commit) }
        return commit.text.map { String(cString: $0) }
    }

    func clear() { if let a = api { a.pointee.clear_composition(session) } }

    func type(_ s: String) {
        guard let a = api else { return }
        for ch in s.unicodeScalars { _ = a.pointee.process_key(session, Int32(ch.value), 0) }
    }

    func candidates(max n: Int = 9) -> (preedit: String, items: [String]) {
        guard let a = api else { return ("", []) }
        var ctx = RimeContext()
        ctx.data_size = Int32(MemoryLayout<RimeContext>.size - MemoryLayout<Int32>.size)
        guard a.pointee.get_context(session, &ctx) != 0 else { return ("", []) }
        defer { _ = a.pointee.free_context(&ctx) }
        let pre = ctx.composition.preedit.map { String(cString: $0) } ?? ""
        var out: [String] = []
        let cnt = Int(ctx.menu.num_candidates)
        if let c = ctx.menu.candidates {
            for i in 0..<min(cnt, n) { if let p = c[i].text { out.append(String(cString: p)) } }
        }
        return (pre, out)
    }

    // 选第 i 个候选并返回上屏文字
    func select(_ i: Int) -> String? {
        guard let a = api else { return nil }
        _ = a.pointee.select_candidate_on_current_page(session, i)
        var commit = RimeCommit()
        commit.data_size = Int32(MemoryLayout<RimeCommit>.size - MemoryLayout<Int32>.size)
        guard a.pointee.get_commit(session, &commit) != 0 else { return nil }
        defer { _ = a.pointee.free_commit(&commit) }
        return commit.text.map { String(cString: $0) }
    }
}

func memoryMB() -> String {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    let used = r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    let avail = Double(os_proc_available_memory()) / 1_048_576
    return String(format: "已用 %.1f MB，剩余可用 %.1f MB", used, avail)
}
