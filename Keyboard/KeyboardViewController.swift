import UIKit

let groupID = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""

// 按住说话按钮图标（设计第 3 款：声波竖条）
func waveIcon(_ color: UIColor, size: CGFloat = 18) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
        let s = size / 24
        let p = UIBezierPath()
        for (x, y0, y1) in [(6.0, 9.0, 15.0), (10.0, 5.0, 19.0), (14.0, 8.0, 16.0), (18.0, 10.0, 14.0)] {
            p.move(to: CGPoint(x: x * s, y: y0 * s)); p.addLine(to: CGPoint(x: x * s, y: y1 * s))
        }
        p.lineWidth = 2.2 * s; p.lineCapStyle = .round
        color.setStroke(); p.stroke()
    }.withRenderingMode(.alwaysOriginal)
}

// 按住说话按钮：看起来是候选栏里的胶囊，可按范围比看到的大一圈
final class TalkButton: UIButton {
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool {
        bounds.insetBy(dx: -14, dy: -10).contains(p)
    }
}

class KeyboardViewController: UIInputViewController, PinyinKeyboardDelegate {
    // 候选栏
    let bar = UIView()
    let log = UILabel()            // 状态文字（没在打拼音时显示）
    let preeditLabel = UILabel()
    let candScroll = UIScrollView()
    let candStack = UIStackView()
    let mic = TalkButton(type: .custom)
    let modeBtn = UIButton(type: .system)
    let barH: CGFloat = 25.67   // 量自系统键盘（17 Pro Max）：面板顶边到第一排键顶与系统一致
    // 键盘
    let kb = PinyinKeyboardView()
    var heightC: NSLayoutConstraint?
    var chinese = true
    var composing = false
    var justCommitted = false
    var predicting = false    // 上屏后显示联想词

    // 语音
    enum Mode { case idle, web, app, waiting }
    var mode = Mode.idle
    var webMic: WebMic?
    var ws: URLSessionWebSocketTask?
    var taskID = ""
    var timeStart = 0.0
    var micOpened = false
    var pressing = false
    var pressStart = Date()
    var releasePending = false
    let haptic = UIImpactFeedbackGenerator(style: .medium)
    let overlay = VoiceOverlay()
    var cancelled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        kb.delegate = self
        for v in [bar, kb] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        log.font = .systemFont(ofSize: 13); log.textColor = .secondaryLabel
        preeditLabel.font = .systemFont(ofSize: 13); preeditLabel.textColor = .secondaryLabel
        candStack.axis = .horizontal; candStack.spacing = 22; candStack.alignment = .center
        candScroll.showsHorizontalScrollIndicator = false
        if #available(iOS 26.0, *) {
            candScroll.topEdgeEffect.isHidden = true
            candScroll.bottomEdgeEffect.isHidden = true
            candScroll.leftEdgeEffect.isHidden = true
            candScroll.rightEdgeEffect.isHidden = true
        }
        candStack.translatesAutoresizingMaskIntoConstraints = false
        candScroll.addSubview(candStack)
        mic.titleLabel?.font = .systemFont(ofSize: 22)
        mic.layer.cornerRadius = 17
        mic.addTarget(self, action: #selector(pressDown), for: .touchDown)
        mic.addTarget(self, action: #selector(pressUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        modeBtn.titleLabel?.font = .systemFont(ofSize: 13)
        modeBtn.setTitleColor(.secondaryLabel, for: .normal)
        modeBtn.addTarget(self, action: #selector(modeTap), for: .touchUpInside)
        for v in [log, preeditLabel, candScroll, mic, modeBtn] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        let h = view.heightAnchor.constraint(equalToConstant: barH + PinyinKeyboardView.height(for: 430))
        h.priority = .defaultHigh
        heightC = h
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: barH),
            kb.topAnchor.constraint(equalTo: bar.bottomAnchor),
            kb.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            kb.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            kb.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mic.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            mic.centerYAnchor.constraint(equalTo: bar.centerYAnchor, constant: 1),   // 不能超出键盘顶边
            mic.widthAnchor.constraint(equalToConstant: 88),
            mic.heightAnchor.constraint(equalToConstant: 24),
            modeBtn.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
            modeBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor, constant: 1),
            modeBtn.widthAnchor.constraint(equalToConstant: 44),
            preeditLabel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            preeditLabel.topAnchor.constraint(equalTo: bar.topAnchor, constant: 1),
            candScroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 4),
            candScroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            candScroll.topAnchor.constraint(equalTo: bar.topAnchor, constant: -6),
            candScroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: 2),
            candStack.leadingAnchor.constraint(equalTo: candScroll.contentLayoutGuide.leadingAnchor, constant: 6),
            candStack.trailingAnchor.constraint(equalTo: candScroll.contentLayoutGuide.trailingAnchor, constant: -6),
            candStack.topAnchor.constraint(equalTo: candScroll.contentLayoutGuide.topAnchor),
            candStack.bottomAnchor.constraint(equalTo: candScroll.contentLayoutGuide.bottomAnchor),
            candStack.heightAnchor.constraint(equalTo: candScroll.frameLayoutGuide.heightAnchor),
            log.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            log.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            log.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        h.isActive = true
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: kb.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        mic.addTarget(self, action: #selector(dragged(_:_:)), for: [.touchDragInside, .touchDragOutside])
        setIdle()
        log.text = hasFullAccess ? "" : "需开启完全访问"
        log.font = .systemFont(ofSize: 11)
        modeBtn.setTitle("中/英", for: .normal)
        refreshUI()
        if hasFullAccess { prepareWebMic() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let w = view.bounds.width
        if w > 0 { heightC?.constant = barH + PinyinKeyboardView.height(for: w) }
    }
    override func viewWillAppear(_ a: Bool) {
        super.viewWillAppear(a)
        if RimeEngine.shared.syncSchema() { gLog("切换词库：\(RimeEngine.shared.schema)") }
        updateReturn()
    }
    override func viewWillDisappear(_ a: Bool) {
        super.viewWillDisappear(a)
        if composing || predicting { RimeEngine.shared.clear(); refreshUI() }
        Journal.shared.flush()
        Journal.shared.upload()
        if RimeEngine.shared.ready { gLog("收起时内存：\(memoryMB())；用户目录：\(RimeEngine.shared.userFiles())") }
    }
    override func textDidChange(_ t: UITextInput?) {
        updateReturn()
        // 输入框被清空（比如消息已发送），把这一句记下来
        if (textDocumentProxy.documentContextBeforeInput ?? "").isEmpty { Journal.shared.flush() }
    }

    // MARK: 拼音
    func ensureRime() -> Bool {
        if !RimeEngine.shared.ready {
            let t0 = Date(); let m0 = memoryMB()
            RimeEngine.shared.setup()
            gLog("Rime 初始化 \(Int(Date().timeIntervalSince(t0) * 1000)) ms；前：\(m0)；后：\(memoryMB())")
            gLog("用户目录：\(RimeEngine.shared.userFiles())")
        }
        return RimeEngine.shared.ready
    }

    func rimeKey(_ code: Int32) {
        guard ensureRime() else { say("Rime 不可用：\(RimeEngine.shared.lastError)"); return }
        let t0 = CACurrentMediaTime()
        RimeEngine.shared.process(code)
        let t1 = CACurrentMediaTime()
        if let c = RimeEngine.shared.takeCommit(), !c.isEmpty { put(c); justCommitted = true }
        refreshUI()
        let t2 = CACurrentMediaTime()
        // 记录慢的按键（超过 30 毫秒），用来找卡顿原因
        if t2 - t0 > 0.03 {
            gLog(String(format: "慢键 %@：引擎 %.0f ms，界面 %.0f ms，总 %.0f ms", RimeEngine.shared.schema, (t1 - t0) * 1000, (t2 - t1) * 1000, (t2 - t0) * 1000))
        }
    }

    func refreshUI() {
        let r = RimeEngine.shared.ready ? RimeEngine.shared.candidates(max: 9) : (preedit: "", items: [])
        let was = composing
        composing = !r.preedit.isEmpty
        predicting = !composing && !r.items.isEmpty
        // 像系统键盘一样，把拼音作为带下划线的标记文字放进输入框
        if composing {
            textDocumentProxy.setMarkedText(r.preedit, selectedRange: NSRange(location: (r.preedit as NSString).length, length: 0))
        } else if was && !justCommitted {
            textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            textDocumentProxy.unmarkText()
        }
        justCommitted = false
        preeditLabel.isHidden = true
        mic.isHidden = true        // 改为长按空格说话
        modeBtn.isHidden = true    // 改为长按 123 切中/英
        candScroll.isHidden = !(composing || predicting)
        log.isHidden = composing || predicting
        candStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, c) in r.items.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(c, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 20, weight: i == 0 ? .medium : .regular)
            b.setTitleColor(.label, for: .normal)
            b.tag = i
            b.addTarget(self, action: #selector(candTap(_:)), for: .touchUpInside)
            candStack.addArrangedSubview(b)
        }
        candScroll.contentOffset = .zero
        updateReturn()
    }

    @objc func candTap(_ b: UIButton) {
        if let c = RimeEngine.shared.select(b.tag), !c.isEmpty { put(c); justCommitted = true }
        refreshUI()
    }

    func updateReturn() {
        if composing { kb.returnTitle = "确认"; kb.returnBlue = false; return }
        let t: String
        switch textDocumentProxy.returnKeyType ?? .default {
        case .send: t = "发送"
        case .search, .google, .yahoo: t = "搜索"
        case .go, .route: t = "sf:arrow.right"   // 系统键盘在网址栏显示蓝色箭头
        case .done: t = "完成"
        case .next: t = "下一项"
        case .join: t = "加入"
        default: t = "sf:return.left"
        }
        kb.returnTitle = t
        kb.returnBlue = t != "sf:return.left"
        switch textDocumentProxy.keyboardType ?? .default {
        case .URL, .webSearch: kb.bottomExtras = ["."]
        case .emailAddress: kb.bottomExtras = ["@", "."]
        default: kb.bottomExtras = []
        }
    }

    @objc func modeTap() { keyFired(.mode) }

    // 往输入框写字都走这里，顺便记进打字日记
    func put(_ s: String, voice: Bool = false) {
        textDocumentProxy.insertText(s)
        guard !privateField else { return }
        if voice { Journal.shared.voice(s) } else { Journal.shared.typed(s) }
    }

    // 验证码、银行卡、电话、纯数字键盘不记录
    var privateField: Bool {
        let p = textDocumentProxy
        if let t = p.textContentType ?? nil {
            if [.oneTimeCode, .creditCardNumber, .password, .newPassword, .telephoneNumber].contains(t) { return true }
            if #available(iOS 17.0, *), [.creditCardSecurityCode, .creditCardExpiration].contains(t) { return true }
        }
        if let k = p.keyboardType, [.numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad].contains(k) { return true }
        return p.isSecureTextEntry ?? false
    }

    func keyFired(_ k: KeyKind) {
        if predicting {
            RimeEngine.shared.clear()
            predicting = false
            refreshUI()
        }
        switch k {
        case .letter(let s):
            if chinese && !kb.shift, let v = s.unicodeScalars.first?.value { rimeKey(Int32(v)) }
            else { if composing { rimeKey(0x20) }; put(kb.shift ? s.uppercased() : s) }
            if kb.shift { kb.shift = false }
        case .char(let s):
            if composing { rimeKey(0x20) }   // 先上屏首选，再输入标点
            put(s)
        case .shift: kb.shift.toggle()
        case .backspace: if composing { rimeKey(0xff08) } else { textDocumentProxy.deleteBackward(); Journal.shared.backspace() }
        case .space: if composing { rimeKey(0x20) } else { put(" ") }
        case .ret: if composing { rimeKey(0xff0d) } else { put("\n") }
        case .toNumbers: kb.page = .numbers
        case .toSymbols: kb.page = .symbols
        case .toLetters: kb.page = .letters
        case .mode:  // 由候选栏左侧“中/英”按钮触发
            if composing { rimeKey(0xff0d) }
            chinese.toggle(); kb.chinese = chinese
            modeBtn.setTitle(chinese ? "中/英" : "英/中", for: .normal)
            say(chinese ? "中文" : "英文")
        }
    }

    // MARK: 语音（按住说话）
    let talkIconColor = UIColor(red: 0x8C / 255.0, green: 0xC7 / 255.0, blue: 0xB5 / 255.0, alpha: 1)   // 青瓷 #8CC7B5
    var idleTalkColor: UIColor { traitCollection.userInterfaceStyle == .dark ? UIColor(white: 0.28, alpha: 1) : UIColor(white: 0.45, alpha: 1) }

    func setIdle() {
        mode = .idle
        mic.isEnabled = true
        mic.setTitle(nil, for: .normal)
        mic.accessibilityLabel = "按住说话"
        mic.setImage(waveIcon(talkIconColor, size: 16), for: .normal)
        mic.backgroundColor = idleTalkColor
        mic.layer.cornerRadius = 12
    }

    func say(_ s: String) {
        gLog(s)
        DispatchQueue.main.async {
            self.log.text = s
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.log.text == s { self.log.text = "" } }
        }
    }

    func gLog(_ s: String) {
        let d = UserDefaults(suiteName: groupID)
        var arr = d?.stringArray(forKey: "kblog") ?? []
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        arr.append("\(f.string(from: Date())) \(s)")
        d?.set(Array(arr.suffix(30)), forKey: "kblog")
    }

    func prepareWebMic() {
        guard webMic == nil else { return }
        let w = WebMic()
        w.onLog = { [weak self] s in
            self?.gLog("[网页] " + s)
            if s.hasPrefix("麦克风已打开") { self?.micOpened = true }
            if s.hasPrefix("getUserMedia 失败") { DispatchQueue.main.async { self?.webFailed(s) } }
        }
        w.onChunk = { [weak self] b in self?.send(b, final: false) }
        w.onLevel = { [weak self] v in DispatchQueue.main.async { self?.maxLevel = max(self?.maxLevel ?? 0, v); self?.overlay.push(level: CGFloat(v)) } }
        view.addSubview(w.web)
        webMic = w
    }

    @objc func pressDown() {
        guard hasFullAccess else { log.text = "请在设置里打开“允许完全访问”"; return }
        guard mode == .idle else { return }
        if composing { rimeKey(0xff0d) }
        pressing = true
        pressStart = Date()
        releasePending = false
        cancelled = false
        haptic.impactOccurred()
        overlay.show()
        mic.backgroundColor = .systemRed
        mic.setImage(waveIcon(.white, size: 16), for: .normal)
        startWeb()
    }

    func voiceBegin() {
        if predicting { RimeEngine.shared.clear(); refreshUI() }
        pressDown()
        kb.talking = pressing
    }
    func voiceMove(_ p: CGPoint) {
        guard pressing else { return }
        let inCancel = p.y + kb.frame.minY < -20     // 手指滑出键盘上方
        if inCancel != overlay.cancelling {
            overlay.setCancel(inCancel)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
    func voiceEnd(cancelled: Bool) {
        kb.talking = false
        if cancelled { overlay.setCancel(true) }
        pressUp()
    }

    @objc func dragged(_ c: UIControl, _ e: UIEvent) {
        guard pressing, let t = e.allTouches?.first else { return }
        let p = t.location(in: view)
        let inCancel = p.y < -20
        if inCancel != overlay.cancelling {
            overlay.setCancel(inCancel)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    @objc func pressUp() {
        guard pressing else { return }
        pressing = false
        haptic.impactOccurred(intensity: 0.5)
        mic.backgroundColor = idleTalkColor
        mic.setImage(waveIcon(talkIconColor, size: 16), for: .normal)
        if overlay.cancelling || Date().timeIntervalSince(pressStart) < 0.3 { cancelVoice(); return }
        overlay.recognizing()
        switch mode {
        case .web: stopWeb()
        case .app: stopApp()
        case .idle: releasePending = true
        case .waiting: break
        }
    }

    func cancelVoice() {
        cancelled = true
        overlay.hide()
        switch mode {
        case .web:
            webMic?.stop {}
            ws?.cancel(with: .normalClosure, reason: nil); ws = nil
            setIdle()
        case .app:
            stopApp()      // 主 App 停止录音，结果在 finish 里丢弃
        case .idle: releasePending = true
        case .waiting: break
        }
        gLog("已取消")
    }

    func startWeb() {
        prepareWebMic()
        mode = .web
        micOpened = false
        taskID = UUID().uuidString
        timeStart = Date().timeIntervalSince1970
        hotContext = Hotwords.context()
        maxLevel = 0
        let t = URLSession.shared.webSocketTask(with: serverURL, protocols: ["binary"])
        ws = t
        t.resume()
        receive(t)
        gLog("正在听")
        webMic?.start()
        let id = taskID
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.mode == .web, self.taskID == id, !self.micOpened else { return }
            self.webFailed("网页麦克风 3 秒内没有打开")
        }
    }

    func webFailed(_ why: String) {
        guard mode == .web else { return }
        gLog("键盘内听写失败：\(why)，改用主 App")
        ws?.cancel(with: .normalClosure, reason: nil); ws = nil
        webMic?.stop {}
        mode = .idle
        startApp()
    }

    func stopWeb() {
        mode = .waiting
        mic.isEnabled = false
        gLog("识别中")
        webMic?.stop { self.send("", final: true) }
        let id = taskID
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.mode == .waiting, self.taskID == id else { return }
            self.ws?.cancel(with: .normalClosure, reason: nil); self.ws = nil
            self.overlay.hide(); self.setIdle(); self.say("等待识别结果超时，请检查服务端")
        }
    }

    var hotContext = ""
    var maxLevel = 0.0

    func send(_ b64: String, final: Bool) {
        guard let t = ws else { return }
        let msg: [String: Any] = ["task_id": taskID, "source": "mic", "data": b64, "is_final": final,
            "time_start": timeStart, "seg_duration": 60, "seg_overlap": 4, "context": hotContext, "language": "auto"]
        guard let j = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: j, encoding: .utf8) else { return }
        t.send(.string(s)) { _ in }
    }

    func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let m):
                var s: String?
                if case .string(let x) = m { s = x } else if case .data(let d) = m { s = String(data: d, encoding: .utf8) }
                if let s, let d = s.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   (j["task_id"] as? String) == self.taskID, (j["is_final"] as? Bool) == true {
                    DispatchQueue.main.async { self.finish(text: (j["text"] as? String) ?? "") }
                    t.cancel(with: .normalClosure, reason: nil)
                    return
                }
                self.receive(t)
            case .failure(let e):
                guard self.ws === t else { return }
                DispatchQueue.main.async {
                    self.webMic?.stop {}
                    self.ws = nil
                    self.setIdle(); self.overlay.hide()
                    self.say("连不上语音服务器：\(e.localizedDescription)")
                }
            }
        }
    }

    func finish(text: String) {
        overlay.hide()
        if cancelled { cancelled = false; ws = nil; setIdle(); return }
        gLog(String(format: "最大音量 %.4f", maxLevel))
        var out = Hotwords.applyRules(text)
        while let l = out.last, "。.，,！!？?、；;".contains(l) { out.removeLast() }
        if Hotwords.isEcho(text, context: hotContext) { gLog("结果是热词复读，已丢弃"); out = "" }
        if out.isEmpty { say("没有识别到语音") } else { put(out, voice: true); gLog("已插入") }
        ws = nil
        setIdle()
    }

    // MARK: 后备：主 App 录音
    func call(_ path: String, timeout: TimeInterval, _ done: @escaping ([String: Any]?, String?) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:18765\(path)")!)
        req.timeoutInterval = timeout
        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { done(j, nil) }
                else { done(nil, err?.localizedDescription ?? "?") }
            }
        }.resume()
    }

    func startApp() {
        gLog("改用主 App 录音")
        call("/start", timeout: 3) { j, _ in
            if let j, (j["ok"] as? Bool) == true {
                self.mode = .app
                if self.releasePending || !self.pressing { self.releasePending = false; self.overlay.recognizing(); self.stopApp(); return }
                self.gLog("正在听（主 App）")
            } else if j == nil {
                self.releasePending = false
                self.setIdle(); self.overlay.hide()
                self.say("正在打开 CapsVoice，启动后点左上角返回")
                self.openMainApp()
            } else { self.setIdle(); self.overlay.hide(); self.say((j?["error"] as? String) ?? "启动失败") }
        }
    }

    func stopApp() {
        mode = .waiting
        mic.isEnabled = false
        call("/stop", timeout: 25) { j, e in
            if let j, (j["ok"] as? Bool) == true { self.finish(text: (j["text"] as? String) ?? "") }
            else { self.setIdle(); self.overlay.hide(); self.say((j?["error"] as? String) ?? e ?? "识别失败") }
        }
    }

    func openMainApp() {
        guard let url = URL(string: "capsvoice://start") else { return }
        var r: UIResponder? = self
        while let n = r {
            if let app = n as? UIApplication { app.open(url, options: [:], completionHandler: nil); return }
            r = n.next
        }
        say("请手动打开 CapsVoice")
    }
}
