import Foundation

// 热词：与 CapsWriter-Offline 2.6 电脑客户端同一格式，放在 App Group 的 hotwords/ 目录
//   hot.txt       每行一个热词；可用 | 写别名（读音相近的说法），别名后 ~~~ 跟黑名单词
//                 例：Claude | Cloud | 克劳德 ~~~ Weather | Sky
//   hot-rule.txt  每行「查找 = 替换」（等号两边有空格），左边是正则，右边可用 \2 引用分组、\s 表示空格
// 手机上：热词（每行第一个词）作为提示交给模型；识别后把别名换成热词，再按规则替换。
// CapsWriter 电脑端用音素模糊匹配，手机端只做别名的精确替换，所以常错的说法要写进别名。
enum Hotwords {
    static let files = ["hot.txt", "hot-rule.txt"]
    static let titles = ["hot.txt": "热词", "hot-rule.txt": "替换规则"]
    static let headers = [
        "hot.txt": "# 热词，每行一个；| 后面写常被认错的说法（别名），~~~ 后面写黑名单词\n# 例：Yvonne | Even | 伊文\n",
        "hot-rule.txt": "# 替换规则，每行：查找 = 替换（等号两边要有空格），左边可以写正则\n",
    ]

    static func groupID() -> String { Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? "" }

    // Mac 版没有 App Group，用自己的文件夹和普通设置
    static var dirOverride: URL?
    static var defaults: UserDefaults? { dirOverride != nil ? .standard : UserDefaults(suiteName: groupID()) }

    static var dir: URL? {
        let d: URL
        if let o = dirOverride { d = o }
        else {
            guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID()) else { return nil }
            d = base.appendingPathComponent("hotwords", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        migrateOld(d)
        return d
    }

    // 早期版本用的 hot-zh.txt / hot-en.txt 合并进 hot.txt
    private static var migrated = false
    private static func migrateOld(_ d: URL) {
        guard !migrated else { return }
        migrated = true
        let fm = FileManager.default
        let hot = d.appendingPathComponent("hot.txt")
        var add: [String] = []
        for old in ["hot-en.txt", "hot-zh.txt"] {
            let u = d.appendingPathComponent(old)
            if let s = try? String(contentsOf: u, encoding: .utf8) { add += entries(s) }
            try? fm.removeItem(at: u)
            try? fm.removeItem(at: d.appendingPathComponent(".base/\(old)"))
        }
        guard !add.isEmpty else { return }
        var cur = (try? String(contentsOf: hot, encoding: .utf8)) ?? headers["hot.txt"]!
        let have = Set(entries(cur))
        for w in add where !have.contains(w) { cur += (cur.hasSuffix("\n") ? "" : "\n") + w + "\n" }
        try? cur.write(to: hot, atomically: true, encoding: .utf8)
    }

    static func url(_ name: String) -> URL? { dir?.appendingPathComponent(name) }

    static func read(_ name: String) -> String {
        guard let u = url(name), let s = try? String(contentsOf: u, encoding: .utf8) else { return headers[name] ?? "" }
        return s
    }

    static func write(_ name: String, _ text: String) {
        guard let u = url(name) else { return }
        try? text.write(to: u, atomically: true, encoding: .utf8)
    }

    // 有效行：去掉空行和注释
    static func entries(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    struct Word { let word: String; let aliases: [String]; let block: [String] }

    static func words() -> [Word] {
        entries(read("hot.txt")).compactMap { line in
            let parts = line.components(separatedBy: "~~~")
            let names = parts[0].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard let w = names.first else { return nil }
            let block = parts.count > 1
                ? parts[1].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : []
            return Word(word: w, aliases: Array(names.dropFirst()), block: block)
        }
    }

    // 交给模型的提示词：每行第一个词，最多 maxChars 字
    static func context(maxChars: Int = 1000) -> String {
        var out: [String] = [], n = 0
        for w in words() {
            if n + w.word.count + 2 > maxChars { break }
            out.append(w.word); n += w.word.count + 2
        }
        return out.joined(separator: ", ")
    }

    static func apply(_ text: String) -> String {
        var s = text
        // 1. 别名 → 热词（英文不分大小写；英文别名要整词匹配；附近有黑名单词就跳过）
        for w in words() where !w.aliases.isEmpty {
            if w.block.contains(where: { s.range(of: $0, options: .caseInsensitive) != nil }) { continue }
            for a in w.aliases.sorted(by: { $0.count > $1.count }) {
                let esc = NSRegularExpression.escapedPattern(for: a)
                let ascii = a.unicodeScalars.allSatisfy { $0.isASCII }
                let pat = ascii ? "(?<![A-Za-z])\(esc)(?![A-Za-z])" : esc
                guard let re = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) else { continue }
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s),
                                                withTemplate: NSRegularExpression.escapedTemplate(for: w.word))
            }
        }
        // 2. 规则：查找 = 替换
        for line in entries(read("hot-rule.txt")) {
            guard let r = line.range(of: " = ") ?? line.range(of: "=") else { continue }
            let l = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            var rt = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty else { continue }
            // Python 写法转成这里的写法：\2 → $2，\s → 空格
            rt = NSRegularExpression.escapedTemplate(for: rt)
            rt = rt.replacingOccurrences(of: "\\\\\\\\([0-9])", with: "\\$$1", options: .regularExpression)
            rt = rt.replacingOccurrences(of: "\\\\s", with: " ")
            if let re = try? NSRegularExpression(pattern: l) {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: rt)
            } else {
                s = s.replacingOccurrences(of: l, with: rt)
            }
        }
        return s
    }

    static func applyRules(_ text: String) -> String { apply(text) }

    // 没说话时，模型会把交给它的热词提示原样「念」出来。
    // 结果里连续出现 3 个以上热词、且热词占了一半以上，就当作复读丢掉。
    static func isEcho(_ text: String, context: String) -> Bool {
        guard !context.isEmpty else { return false }
        let set = Set(context.components(separatedBy: ", ").map { $0.lowercased() })
        let tokens = text.components(separatedBy: CharacterSet(charactersIn: ",，、;；。.!！?？ \n"))
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return false }
        let hit = tokens.filter { set.contains($0) }.count
        return hit >= 3 && hit * 2 >= tokens.count
    }
}
