import UIKit

// 26 键拼音键盘：键位按 iOS 系统键盘的规律，根据屏宽计算（15 Pro Max 430pt、17 Pro Max 440pt 自动适配）
enum KeyKind: Equatable {
    case letter(String), char(String), shift, backspace, toNumbers, toLetters, toSymbols, mode, space, ret
}
enum KBPage { case letters, numbers, symbols }

protocol PinyinKeyboardDelegate: AnyObject {
    func keyFired(_ k: KeyKind)
    // 长按空格说话
    func voiceBegin()
    func voiceMove(_ p: CGPoint)      // 手指位置（本视图坐标）
    func voiceEnd(cancelled: Bool)
}

struct KBKey { let kind: KeyKind; let frame: CGRect; let row: Int; let title: String; let functional: Bool }

final class PinyinKeyboardView: UIView {
    weak var delegate: PinyinKeyboardDelegate?
    var page: KBPage = .letters { didSet { if page != oldValue { rebuild() } } }
    var shift = false { didSet { if shift != oldValue { rebuild() } } }
    var chinese = true { didSet { if chinese != oldValue { rebuild() } } }
    var returnTitle = "换行" { didSet { if returnTitle != oldValue { rebuild() } } }
    var returnBlue = false { didSet { if returnBlue != oldValue { rebuild() } } }
    // 网址栏、邮箱等输入框：系统键盘底排在空格和换行之间多出 "."（或 "@"、"."）
    var bottomExtras: [String] = [] { didSet { if bottomExtras != oldValue { rebuild() } } }
    // 说话时空格键变红（不重建布局，以免打断正在按着的手指）
    var talking = false { didSet { if let i = keys.firstIndex(where: { $0.kind == .space }), i < caps.count { caps[i].backgroundColor = keyColor(keys[i], pressed: false) } } }
    private var longTimer: Timer?
    private var longFired = false
    private var voiceTouch: ObjectIdentifier?

    // ---- 尺寸（集中在这里，方便对照系统键盘微调）----
    // 以下数值量自 iPhone 15 Pro Max 系统拼音键盘截图（iOS 27.2，430pt 宽）
    static let side: CGFloat = 6.67       // 左右边距
    static let gap: CGFloat = 6           // 按键横向间距
    static let top: CGFloat = 4
    static func rowHeight(_ w: CGFloat) -> CGFloat { w >= 428 ? 56 : 54 }
    static func height(for w: CGFloat) -> CGFloat { rowHeight(w) * 4 + top + 2 }
    static let keyHeight: CGFloat = 44.67

    private var keys: [KBKey] = []
    private var caps: [UIView] = []
    private var lastWidth: CGFloat = 0
    private var active: [ObjectIdentifier: Int] = [:]
    private let popup = UIView()
    private let popupLabel = UILabel()
    private var popupOwner = -1
    private var repeatTimer: Timer?
    private var repeatTouch: ObjectIdentifier?
    private let tick = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        clipsToBounds = false
        popup.isHidden = true
        popup.layer.cornerRadius = 9
        popup.layer.shadowOpacity = 0.3; popup.layer.shadowRadius = 3; popup.layer.shadowOffset = .zero
        popupLabel.textAlignment = .center
        popupLabel.font = .systemFont(ofSize: 34)
        popup.addSubview(popupLabel)
        addSubview(popup)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != lastWidth { lastWidth = bounds.width; rebuild() }
    }
    override func traitCollectionDidChange(_ p: UITraitCollection?) { super.traitCollectionDidChange(p); rebuild() }

    private var dark: Bool { traitCollection.userInterfaceStyle == .dark }
    private func keyColor(_ k: KBKey, pressed: Bool) -> UIColor {
        if k.kind == .space && talking { return .systemRed }
        if case .ret = k.kind, returnBlue { return pressed ? fnColor : .systemBlue }
        // 深色模式：所有按键同一底色（系统键盘也是所有键同色），按下变亮
        if dark { return pressed || (k.kind == .shift && shift) ? darkPressed : darkKey }
        if case .shift = k.kind, shift { return letterColor }
        let fn = k.functional
        return (fn != pressed) ? fnColor : letterColor
    }
    // 用户选的第 10 款“雾灰青”（系统原色是 #434343）
    private let darkKey = UIColor(red: 0x3F / 255.0, green: 0x4A / 255.0, blue: 0x4D / 255.0, alpha: 1)
    private let darkPressed = UIColor(red: 0x62 / 255.0, green: 0x70 / 255.0, blue: 0x74 / 255.0, alpha: 1)
    private var letterColor: UIColor { dark ? UIColor(white: 0.42, alpha: 1) : .white }
    private var fnColor: UIColor { dark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) }

    func rebuild() {
        caps.forEach { $0.removeFromSuperview() }
        caps = []
        hidePopup()
        let W = bounds.width
        guard W > 0 else { return }
        let oldCount = keys.count
        keys = layout(W)
        if keys.count != oldCount && voiceTouch == nil { active.removeAll() }
        for k in keys {
            let v = UIView(frame: k.frame)
            v.layer.cornerRadius = 8.5
            v.backgroundColor = keyColor(k, pressed: false)
            v.layer.shadowColor = UIColor.black.cgColor
            v.layer.shadowOpacity = dark ? 0.4 : 0.3
            v.layer.shadowOffset = CGSize(width: 0, height: 1); v.layer.shadowRadius = 0
            v.isUserInteractionEnabled = false
            if k.title.hasPrefix("space:") {
                let l = UILabel(frame: CGRect(x: v.bounds.width - 26, y: v.bounds.height - 20, width: 20, height: 16))
                l.text = String(k.title.dropFirst(6)); l.font = .systemFont(ofSize: 11)
                l.textColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(0.45)
                l.textAlignment = .right
                v.addSubview(l)
            } else if k.title.hasPrefix("sf:") {
                let iv = UIImageView(image: UIImage(systemName: String(k.title.dropFirst(3)),
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)))
                iv.tintColor = (k.kind == .ret && returnBlue) ? .white : (dark ? .white : .black)
                iv.contentMode = .center; iv.frame = v.bounds
                v.addSubview(iv)
            } else {
                let l = UILabel(frame: v.bounds)
                l.textAlignment = .center
                l.text = k.title
                l.textColor = (k.kind == .ret && returnBlue) ? .white : (dark ? .white : .black)
                switch k.kind {
                case .letter:
                    l.font = .systemFont(ofSize: 25)
                    // 截图实测：系统键盘的字母比键框正中高 2.33pt（26 个字母一致）
                    l.frame = v.bounds.offsetBy(dx: 0, dy: -2.33)
                case .char: l.font = .systemFont(ofSize: k.title.count > 1 ? 18 : 23)
                default: l.font = .systemFont(ofSize: 16)
                }
                v.addSubview(l)
            }
            addSubview(v); caps.append(v)
        }
        bringSubviewToFront(popup)
    }

    private func layout(_ W: CGFloat) -> [KBKey] {
        let side = Self.side, g = Self.gap, R = Self.rowHeight(W)
        let kh = Self.keyHeight
        let k = (W - 2 * side - 9 * g) / 10    // 430pt 时 36.33
        let fw = k * 1.34                       // ⇧ ⌫：48.7
        let b = 99.67 * W / 430                 // 123
        let rw = 100 * W / 430                  // ⏎
        func y(_ r: Int) -> CGFloat { Self.top + CGFloat(r) * R + 51 - kh }   // 键底与之前一致
        var out: [KBKey] = []
        func add(_ kind: KeyKind, _ x: CGFloat, _ w: CGFloat, _ r: Int, _ t: String, _ fn: Bool) {
            out.append(KBKey(kind: kind, frame: CGRect(x: x, y: y(r), width: w, height: kh), row: r, title: t, functional: fn))
        }
        func row(_ cs: [String], _ r: Int, _ x0: CGFloat, _ w: CGFloat, letters: Bool) {
            for (i, c) in cs.enumerated() {
                add(letters ? .letter(c) : .char(c), x0 + CGFloat(i) * (w + g), w, r, letters && shift ? c.uppercased() : c, false)
            }
        }
        func chars(_ s: String) -> [String] { s.map { String($0) } }
        let letterStart = (W - (7 * k + 6 * g)) / 2
        func punct(_ cs: [String]) {
            let gapBig = letterStart - (side + fw)
            let inner = W - 2 * (side + fw + gapBig)
            let pw = (inner - 4 * g) / 5
            row(cs, 2, side + fw + gapBig, pw, letters: false)
        }
        // 底排与系统一致：123 ｜ 空格 ｜ ⏎（中/英切换不占键位，在空格右下角标示）
        func bottom(_ first: KeyKind, _ t: String) {
            add(first, side, b, 3, t, true)
            let sx = side + b + g
            // 量自 17 Pro Max 网址栏：. 与字母键同宽，⏎ 缩到 70pt（440pt 屏）
            let r = bottomExtras.isEmpty ? rw : 70 * W / 440
            let extrasW = CGFloat(bottomExtras.count) * (k + g)
            add(.space, sx, W - side - r - g - sx - extrasW, 3, chinese ? "space:拼" : "space:英", false)
            var x = W - side - r - extrasW
            for e in bottomExtras { add(.char(e), x, k, 3, e, false); x += k + g }
            add(.ret, W - side - r, r, 3, returnTitle, true)
        }
        switch page {
        case .letters:
            row(chars("qwertyuiop"), 0, side, k, letters: true)
            row(chars("asdfghjkl"), 1, side + (k + g) / 2, k, letters: true)
            add(.shift, side, fw, 2, shift ? "sf:shift.fill" : "sf:shift", true)
            row(chars("zxcvbnm"), 2, letterStart, k, letters: true)
            add(.backspace, W - side - fw, fw, 2, "sf:delete.left", true)
            bottom(.toNumbers, "123")
        case .numbers:
            row(chars("1234567890"), 0, side, k, letters: false)
            // 中文用中文标点；英文与苹果英文键盘一致
            row(chinese ? ["-", "/", "：", "；", "（", "）", "¥", "@", "“", "”"]
                        : ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""], 1, side, k, letters: false)
            add(.toSymbols, side, fw, 2, "#+=", true)
            punct(chinese ? ["。", "，", "、", "？", "！"] : [".", ",", "?", "!", "'"])
            add(.backspace, W - side - fw, fw, 2, "sf:delete.left", true)
            bottom(.toLetters, chinese ? "拼音" : "ABC")
        case .symbols:
            row(chinese ? ["【", "】", "｛", "｝", "#", "%", "^", "*", "+", "="]
                        : ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="], 0, side, k, letters: false)
            row(chinese ? ["_", "—", "\\", "｜", "～", "《", "》", "$", "&", "·"]
                        : ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"], 1, side, k, letters: false)
            add(.toNumbers, side, fw, 2, "123", true)
            punct(chinese ? ["…", "，", "^_^", "？", "！"] : [".", ",", "?", "!", "'"])
            add(.backspace, W - side - fw, fw, 2, "sf:delete.left", true)
            bottom(.toLetters, chinese ? "拼音" : "ABC")
        }
        return out
    }

    // 没有死角：按行定位，再取这一行里横向最近的键
    private func keyIndex(at p: CGPoint) -> Int? {
        guard !keys.isEmpty else { return nil }
        let R = Self.rowHeight(bounds.width)
        let r = max(0, min(3, Int((p.y - Self.top) / R)))
        var best: Int?; var bestD = CGFloat.greatestFiniteMagnitude
        for (i, k) in keys.enumerated() where k.row == r {
            let f = k.frame
            let d = p.x < f.minX ? f.minX - p.x : (p.x > f.maxX ? p.x - f.maxX : 0)
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    private func firesOnDown(_ k: KeyKind) -> Bool { k == .shift || k == .backspace }
    private func isTyping(_ k: KeyKind) -> Bool {
        if case .letter = k { return true }; if case .char = k { return true }; return false
    }

    override func touchesBegan(_ ts: Set<UITouch>, with e: UIEvent?) {
        for t in ts {
            // 快速连打：新手指按下时，先把还没松开的字母键打出去
            let pending = active.filter { let k = keys[$0.value].kind; return !firesOnDown(k) && k != .space && k != .toNumbers }
            for (id, j) in pending { active[id] = nil; unpress(j); fire(j) }
            guard voiceTouch == nil else { continue }          // 说话时不接受别的按键
            guard let i = keyIndex(at: t.location(in: self)) else { continue }
            active[ObjectIdentifier(t)] = i
            press(i)
            tick.impactOccurred(intensity: 0.5)
            let kind = keys[i].kind
            if kind == .space || kind == .toNumbers {
                longFired = false
                longTimer?.invalidate()
                let id = ObjectIdentifier(t)
                longTimer = Timer.scheduledTimer(withTimeInterval: kind == .space ? 0.2 : 0.45, repeats: false) { [weak self] _ in
                    guard let self, self.active[id] == i else { return }
                    self.longFired = true
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if kind == .space { self.voiceTouch = id; self.delegate?.voiceBegin() }
                    else { self.delegate?.keyFired(.mode) }       // 长按 123 切中/英
                }
            }
            if firesOnDown(keys[i].kind) {
                let kind = keys[i].kind
                if kind == .backspace { repeatTouch = ObjectIdentifier(t); startRepeat(); fire(i) }
                else { active[ObjectIdentifier(t)] = nil; fire(i) }   // shift 会重建布局
            }
        }
    }

    override func touchesMoved(_ ts: Set<UITouch>, with e: UIEvent?) {
        for t in ts {
            let id = ObjectIdentifier(t)
            if id == voiceTouch { delegate?.voiceMove(t.location(in: self)); continue }
            guard let i = active[id], isTyping(keys[i].kind),
                  let n = keyIndex(at: t.location(in: self)), n != i, isTyping(keys[n].kind) else { continue }
            unpress(i); active[id] = n; press(n)
        }
    }

    override func touchesEnded(_ ts: Set<UITouch>, with e: UIEvent?) {
        for t in ts {
            let id = ObjectIdentifier(t)
            if id == repeatTouch { repeatTouch = nil; stopRepeat() }
            guard let i = active.removeValue(forKey: id) else { continue }
            unpress(i)
            let kind = keys[i].kind
            if kind == .space || kind == .toNumbers { longTimer?.invalidate() }
            if id == voiceTouch { voiceTouch = nil; delegate?.voiceEnd(cancelled: false); continue }
            if (kind == .space || kind == .toNumbers) && longFired { longFired = false; continue }
            if kind == .backspace { stopRepeat() } else { fire(i) }
        }
    }

    override func touchesCancelled(_ ts: Set<UITouch>, with e: UIEvent?) {
        for t in ts {
            let id = ObjectIdentifier(t)
            if let i = active.removeValue(forKey: id) { unpress(i) }
            if id == voiceTouch { voiceTouch = nil; delegate?.voiceEnd(cancelled: true) }
            if id == repeatTouch { repeatTouch = nil }
        }
        longTimer?.invalidate(); longFired = false
        stopRepeat()
    }

    private func fire(_ i: Int) { guard i < keys.count else { return }; delegate?.keyFired(keys[i].kind) }

    private func press(_ i: Int) {
        guard i < caps.count else { return }
        caps[i].backgroundColor = keyColor(keys[i], pressed: true)
        let k = keys[i]
        guard isTyping(k.kind), k.row < 3 else { return }
        let w = k.frame.width + 14, h = k.frame.height + 6
        var x = k.frame.midX - w / 2
        x = max(1, min(bounds.width - w - 1, x))
        popup.frame = CGRect(x: x, y: k.frame.minY - h - 4, width: w, height: h)
        popup.backgroundColor = dark ? darkPressed : letterColor
        popupLabel.frame = popup.bounds
        popupLabel.textColor = dark ? .white : .black
        popupLabel.text = k.title
        popup.isHidden = false
        popupOwner = i
    }

    private func unpress(_ i: Int) {
        guard i < caps.count else { return }
        caps[i].backgroundColor = keyColor(keys[i], pressed: false)
        if popupOwner == i { hidePopup() }
    }
    private func hidePopup() { popup.isHidden = true; popupOwner = -1 }

    private func startRepeat() {
        stopRepeat()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.delegate?.keyFired(.backspace)
            }
        }
    }
    private func stopRepeat() { repeatTimer?.invalidate(); repeatTimer = nil }
}
