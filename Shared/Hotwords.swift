import Foundation

// 热词：与 CapsWriter-Offline 电脑客户端同一格式，三个文件放在 App Group 的 hotwords/ 目录
//   hot-zh.txt  中文热词，每行一个，# 开头是注释
//   hot-en.txt  英文热词，每行一个
//   hot-rule.txt 替换规则，每行「左边 = 右边」，左边是正则（写错就按普通文字处理）
// 热词作为提示词交给模型（context 字段）；规则在识别结果出来后由手机替换。
enum Hotwords {
    static let files = ["hot-zh.txt", "hot-en.txt", "hot-rule.txt"]
    static let titles = ["hot-zh.txt": "中文热词", "hot-en.txt": "英文热词", "hot-rule.txt": "替换规则"]
    static let headers = [
        "hot-zh.txt": "# 中文热词，每行一个，# 开头的行是注释\n",
        "hot-en.txt": "# 英文热词（人名、品牌、术语），每行一个，# 开头的行是注释\n",
        "hot-rule.txt": "# 替换规则，每行一条：左边 = 右边，左边可以写正则\n# 例：伊文 = Yvonne\n",
    ]

    static func groupID() -> String { Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? "" }

    // Mac 版没有 App Group，用自己的文件夹和普通设置
    static var dirOverride: URL?
    static var defaults: UserDefaults? { dirOverride != nil ? .standard : UserDefaults(suiteName: groupID()) }

    static var dir: URL? {
        if let d = dirOverride {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            return d
        }
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID()) else { return nil }
        let d = base.appendingPathComponent("hotwords", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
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

    // 交给模型的提示词：中英文热词合在一起，最多 maxChars 字
    static func context(maxChars: Int = 1500) -> String {
        var out: [String] = [], n = 0
        for w in entries(read("hot-en.txt")) + entries(read("hot-zh.txt")) {
            if n + w.count + 2 > maxChars { break }
            out.append(w); n += w.count + 2
        }
        return out.joined(separator: ", ")
    }

    static func rules() -> [(NSRegularExpression?, String, String)] {
        entries(read("hot-rule.txt")).compactMap { line in
            guard let r = line.range(of: "=") else { return nil }
            let l = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let rt = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty else { return nil }
            return (try? NSRegularExpression(pattern: l), l, rt)
        }
    }

    static func applyRules(_ text: String) -> String {
        var s = text
        for (re, l, r) in rules() {
            if let re {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s),
                                                withTemplate: NSRegularExpression.escapedTemplate(for: r))
            } else {
                s = s.replacingOccurrences(of: l, with: r)
            }
        }
        return s
    }
}
